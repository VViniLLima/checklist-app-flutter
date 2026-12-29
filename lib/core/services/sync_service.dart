import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import '../../features/shopping_list/models/pending_operation.dart';
import '../../features/shopping_list/models/shopping_item.dart';
import '../../features/shopping_list/data/sync_queue_repository.dart';

/// UUID regex pattern for validation (any version).
final _uuidRegex = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// Returns true if [value] is a valid UUID string.
bool _isValidUuid(String value) => _uuidRegex.hasMatch(value);

/// Envia ao Supabase as alterações feitas no aparelho, na ordem em que ocorreram.
///
/// Toda alteração entra na fila antes de ser enviada e só sai dela quando o
/// banco confirma. Uma falha pode ser:
/// - **temporária** (rede, servidor fora do ar, sessão expirada): a fila para e
///   tenta de novo com intervalos crescentes, sem limite de tentativas;
/// - **definitiva** (o banco recusou): a operação fica guardada com o motivo.
///   As que dependem dela esperam, e as demais continuam.
class SyncService extends ChangeNotifier {
  static const _requestTimeout = Duration(seconds: 30);

  final SyncQueueRepository _queueRepo;
  final dynamic _supabaseService; // Use dynamic to allow mocking in tests
  final Connectivity _connectivity;
  final Duration Function(int attempt) _retryDelay;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Future<void>? _processing;
  bool _runAgain = false;
  Timer? _retryTimer;
  bool _isDisposed = false;

  /// Conta conectada. Só as operações dela são enviadas.
  String? _currentUserId;

  int _changeCount = 0;
  int _pendingCount = 0;
  int _failedCount = 0;
  String? _lastError;

  // Getters for UI
  SyncStatusState get status => _processing != null
      ? SyncStatusState.syncing
      : _failedCount > 0
      ? SyncStatusState.error
      : SyncStatusState.idle;

  /// Alterações que ainda serão enviadas.
  int get pendingCount => _pendingCount;

  /// Alterações recusadas pelo banco, guardadas para nova tentativa.
  int get failedCount => _failedCount;

  /// Motivo da recusa mais antiga.
  String? get lastError => _lastError;

  SyncService({
    required SyncQueueRepository queueRepo,
    required dynamic supabaseService,
    Connectivity? connectivity,
    Duration Function(int attempt)? retryDelay,
  }) : _queueRepo = queueRepo,
       _supabaseService = supabaseService,
       _connectivity = connectivity ?? Connectivity(),
       _retryDelay = retryDelay ?? defaultRetryDelay;

  /// 5 s, 10 s, 20 s... até 5 minutos.
  static Duration defaultRetryDelay(int attempt) =>
      Duration(seconds: (5 * (1 << (attempt - 1).clamp(0, 6))).clamp(5, 300));

  /// Initializes the service and starts listening to connectivity changes.
  ///
  /// O que foi recusado antes ganha uma nova chance a cada abertura do app,
  /// pois uma atualização do app ou do banco pode ter resolvido a causa.
  Future<void> initialize() async {
    _connectivitySub = _connectivity.onConnectivityChanged.listen(
      _onConnectivityChanged,
    );
    await retryFailed();
  }

  /// Informa a conta conectada (nulo ao sair) e envia o que ela tem pendente.
  ///
  /// Operações de outras contas usadas no aparelho ficam na fila até o próximo
  /// login delas: o banco as recusaria com a sessão atual.
  void setCurrentUser(String? userId) {
    if (_currentUserId == userId) return;
    _currentUserId = userId;
    _retryTimer?.cancel();
    unawaited(_refreshCounts());
    unawaited(processQueue());
  }

  /// Tenta enviar novamente as alterações recusadas pelo banco.
  Future<void> retryFailed() async {
    await _queueRepo.transform(
      (queue) => [for (final op in queue) op.hasFailed ? op.cleared() : op],
    );
    await _refreshCounts();
    unawaited(processQueue());
  }

  /// Aumenta a cada alteração colocada na fila. Permite saber se algo mudou
  /// durante uma leitura da nuvem.
  int get changeCount => _changeCount;

  /// Alterações da conta conectada que ainda não chegaram ao banco, em ordem.
  Future<List<PendingOperation>> unsentOperations() => _loadUserQueue();

  /// Retira da fila as operações sem efeito e troca as ajustadas, depois de
  /// comparar com o que está na nuvem.
  Future<void> resolveConflicts({
    required Set<String> obsoleteIds,
    required Map<String, PendingOperation> corrected,
  }) async {
    if (obsoleteIds.isEmpty && corrected.isEmpty) return;
    await _queueRepo.transform(
      (queue) => [
        for (final op in queue)
          if (!obsoleteIds.contains(op.id)) corrected[op.id] ?? op,
      ],
    );
    await _refreshCounts();
    unawaited(processQueue());
  }

  /// Listas cuja finalização ainda está na fila.
  Future<Set<String?>> queuedFinalizations() async => {
    for (final op in await _loadUserQueue())
      if (op.type == PendingOperationType.finalizeList) op.targetId,
  };

  /// Enqueues a new operation for sync.
  Future<bool> enqueue(PendingOperation operation) => enqueueAll([operation]);

  /// Coloca as operações na fila, em ordem, e inicia o envio se houver conexão.
  ///
  /// Retorna se há conexão, ou seja, se o envio já pode começar.
  Future<bool> enqueueAll(List<PendingOperation> operations) async {
    _changeCount++;
    await _queueRepo.transform(
      (queue) => operations.fold(
        queue,
        (queue, op) => _append(
          queue,
          op.ownerId == null ? op.copyWith(ownerId: _currentUserId) : op,
        ),
      ),
    );
    await _refreshCounts();

    final online = await isOnline();
    // Durante o intervalo entre tentativas, a nova operação espera junto
    if (online && !(_retryTimer?.isActive ?? false)) unawaited(processQueue());
    return online;
  }

  /// Envia as operações pendentes. Se um envio já estiver em andamento, espera
  /// por ele.
  Future<void> processQueue() {
    if (_processing case final current?) {
      _runAgain = true;
      return current;
    }
    if (_currentUserId == null) return Future.value();
    _retryTimer?.cancel();
    return _processing = _processLoop();
  }

  Future<void> _processLoop() async {
    try {
      // O `await` inicial garante que `_processing` já foi definido ao terminar
      await Future<void>.value();
      if (!_isDisposed) notifyListeners();
      do {
        _runAgain = false;
        if (!await isOnline() || !await _sendPending()) break;
      } while (_runAgain);
    } finally {
      _processing = null;
    }
    await _refreshCounts();
  }

  /// Retorna falso se parou por uma falha temporária.
  Future<bool> _sendPending() async {
    while (true) {
      final userId = _currentUserId;
      final operation = _nextOperation(await _loadUserQueue());
      if (operation == null) return true;

      try {
        await _processOperation(operation).timeout(_requestTimeout);
        await _queueRepo.remove(operation.id);
        debugPrint('SyncService: Synced ${operation.type.name}');
      } catch (e) {
        // A falha pode ter vindo da troca de conta durante o envio
        if (userId != _currentUserId) continue;

        debugPrint('SyncService: Failed to sync ${operation.type.name}: $e');
        if (_isPermanent(e)) {
          await _queueRepo.replace(operation.copyWith(error: e.toString()));
        } else {
          final attempt = operation.retryCount + 1;
          await _queueRepo.replace(operation.copyWith(retryCount: attempt));
          _scheduleRetry(attempt);
          return false;
        }
      }
      await _refreshCounts();
    }
  }

  void _scheduleRetry(int attempt) {
    _retryTimer?.cancel();
    if (_isDisposed) return;
    _retryTimer = Timer(_retryDelay(attempt), () => unawaited(processQueue()));
  }

  /// Se o banco recusou a operação e repeti-la teria o mesmo resultado.
  static bool _isPermanent(Object error) {
    // Dados inválidos na própria operação (ex.: campo ausente)
    if (error is Error || error is FormatException) return true;
    if (error is! PostgrestException) return false;
    // Sem sessão válida, a permissão é negada à tabela inteira. Com a sessão
    // renovada, o envio funciona.
    if (error.message.startsWith('permission denied')) return false;
    // 22 e 23: dado inválido ou restrição; 42: permissão ou estrutura;
    // P0: exceção de gatilho; PGRST1 e PGRST2: requisição ou esquema
    return RegExp(r'^(22|23|42|P0|PGRST[12])').hasMatch(error.code ?? '');
  }

  /// Primeira operação que pode ser enviada agora.
  ///
  /// Pula as recusadas e as que dependem delas: alterar um registro que não
  /// chegou a ser criado não gera erro no banco, e a alteração se perderia.
  static PendingOperation? _nextOperation(List<PendingOperation> queue) {
    final missing = <String?>{}; // registros cuja criação não foi aceita
    final waiting = <String?>{}; // registros com alteração anterior parada
    final incompleteLists = <Object?>{}; // listas com qualquer alteração parada
    for (final op in queue) {
      final isBlocked =
          op.hasFailed ||
          missing.contains(op.targetId) ||
          waiting.contains(op.targetId) ||
          op.requiredIds.any(missing.contains) ||
          // O histórico copia os itens, então a lista precisa estar completa
          (op.type == PendingOperationType.finalizeList &&
              incompleteLists.contains(op.targetId));
      if (!isBlocked) return op;
      incompleteLists.add(op.payload['listId']);
      (op.isCreate ? missing : waiting).add(op.targetId);
    }
    return null;
  }

  /// Acrescenta [op] à fila. Uma exclusão torna desnecessário o que estava
  /// parado para o mesmo registro.
  static List<PendingOperation> _append(
    List<PendingOperation> queue,
    PendingOperation op,
  ) {
    if (!op.isDelete) return [...queue, op];

    final id = op.targetId;
    final wasRefused = queue.any(
      (o) => o.isCreate && o.hasFailed && o.targetId == id,
    );
    if (!wasRefused) {
      return [
        for (final o in queue)
          if (!(o.hasFailed && o.targetId == id)) o,
        op,
      ];
    }

    // O registro nunca existiu no banco: não há o que excluir lá
    if (op.type == PendingOperationType.deleteCategory) {
      return [
        for (final o in queue)
          if (o.targetId != id)
            o.requiredIds.contains(id)
                ? o.copyWith(payload: {...o.payload}..remove('categoryId'))
                : o,
      ];
    }
    final gone = <String?>{id};
    return queue.where((o) {
      final isGone =
          gone.contains(o.targetId) || o.requiredIds.any(gone.contains);
      if (isGone && o.isCreate) gone.add(o.targetId);
      return !isGone;
    }).toList();
  }

  /// Operações da conta conectada, em ordem.
  Future<List<PendingOperation>> _loadUserQueue() async {
    final userId = _currentUserId;
    if (userId == null) return [];
    return (await _queueRepo.loadQueue())
        .where((op) => op.ownerId == null || op.ownerId == userId)
        .toList();
  }

  /// Se o aparelho tem conexão.
  Future<bool> isOnline() async {
    final results = await _connectivity.checkConnectivity();
    return results.isNotEmpty && results.last != ConnectivityResult.none;
  }

  /// Processes a single operation.
  Future<void> _processOperation(PendingOperation operation) async {
    switch (operation.type) {
      case PendingOperationType.createList:
        await _processCreateList(operation);
        break;
      case PendingOperationType.renameList:
        await _processRenameList(operation);
        break;
      case PendingOperationType.updateList:
        await _processUpdateList(operation);
        break;
      case PendingOperationType.finalizeList:
        await _processFinalizeList(operation);
        break;
      case PendingOperationType.deleteList:
        await _processDeleteList(operation);
        break;
      case PendingOperationType.createCategory:
        await _processCreateCategory(operation);
        break;
      case PendingOperationType.updateCategory:
        await _processUpdateCategory(operation);
        break;
      case PendingOperationType.deleteCategory:
        await _processDeleteCategory(operation);
        break;
      case PendingOperationType.createItem:
        await _processCreateItem(operation);
        break;
      case PendingOperationType.updateItem:
        await _processUpdateItem(operation);
        break;
      case PendingOperationType.deleteItem:
        await _processDeleteItem(operation);
        break;
    }
  }

  /// Processes a createList operation.
  Future<void> _processCreateList(PendingOperation operation) async {
    final payload = operation.payload;
    final id = operation.targetId!;

    if (!_isValidUuid(id)) {
      debugPrint(
        'SyncService: Skipping createList with invalid id "$id" (not a UUID)',
      );
      return;
    }

    await _supabaseService.insertList(
      id: id,
      userId: payload['userId'] as String,
      name: payload['name'] as String,
      origem: payload['origem'] as String? ?? 'manual',
      favorita: payload['favorita'] as bool? ?? false,
    );
    debugPrint('SyncService: Created list $id');
  }

  /// Processes a renameList operation.
  Future<void> _processRenameList(PendingOperation operation) async {
    final payload = operation.payload;
    final listId = payload['listId'] as String;
    final newName = payload['newName'] as String;

    await _supabaseService.updateListName(listId, newName);
    debugPrint('SyncService: Renamed list $listId to $newName');
  }

  /// Processes an updateList operation.
  Future<void> _processUpdateList(PendingOperation operation) async {
    final payload = operation.payload;
    await _supabaseService.updateListFavorite(
      payload['listId'] as String,
      payload['favorita'] as bool,
    );
  }

  /// Processes a finalizeList operation.
  Future<void> _processFinalizeList(PendingOperation operation) async {
    final payload = operation.payload;
    await _supabaseService.finalizeList(
      listId: payload['listId'] as String,
      localCompra: payload['local'] as String,
      dataCompra: DateTime.parse(payload['data'] as String),
      valorTotalCentavos: payload['valorTotalCentavos'] as int,
      finalizadoEm: DateTime.parse(payload['finalizadoEm'] as String),
    );
  }

  /// Processes a deleteList operation.
  Future<void> _processDeleteList(PendingOperation operation) async {
    final payload = operation.payload;
    final listId = payload['listId'] as String;

    // Skip operations with invalid (non-UUID) list IDs — these were created
    // before UUID generation was introduced and cannot be synced.
    if (!_isValidUuid(listId)) {
      debugPrint(
        'SyncService: Skipping deleteList with invalid listId "$listId" (not a UUID)',
      );
      return;
    }

    await _supabaseService.deleteList(listId);
    debugPrint('SyncService: Deleted list $listId');
  }

  /// Processes a createCategory operation.
  Future<void> _processCreateCategory(PendingOperation operation) async {
    final payload = operation.payload;
    final listId = payload['listId'] as String;
    final name = payload['name'] as String;
    final corHex = payload['corHex'] as String;
    final ordem = payload['ordem'] as int;

    // Skip operations with invalid (non-UUID) list IDs — these were created
    // before UUID generation was introduced and cannot be synced.
    if (!_isValidUuid(listId)) {
      debugPrint(
        'SyncService: Skipping createCategory with invalid listId "$listId" (not a UUID)',
      );
      return;
    }

    final id = operation.targetId!;
    await _supabaseService.insertCategory(
      id: id,
      listId: listId,
      name: name,
      corHex: corHex,
      ordem: ordem,
      colapsada: payload['colapsada'] as bool? ?? false,
    );

    debugPrint('SyncService: Created category $id in list $listId');
  }

  /// Processes an updateCategory operation.
  Future<void> _processUpdateCategory(PendingOperation operation) async {
    final payload = operation.payload;
    final categoryId = payload['categoryId'] as String;
    final newName = payload['newName'] as String?;
    final newCorHex = payload['newCorHex'] as String?;
    final newColapsada = payload['newColapsada'] as bool?;
    final newOrdem = payload['newOrdem'] as int?;

    // Skip operations with invalid (non-UUID) category IDs — these were created
    // before UUID generation was introduced and cannot be synced.
    if (!_isValidUuid(categoryId)) {
      debugPrint(
        'SyncService: Skipping updateCategory with invalid categoryId "$categoryId" (not a UUID)',
      );
      return;
    }

    if (newCorHex != null) {
      await _supabaseService.updateCategoryColor(categoryId, newCorHex);
    }
    if (newName != null) {
      await _supabaseService.updateCategoryName(categoryId, newName);
    }
    if (newColapsada != null) {
      await _supabaseService.updateCategoryCollapsed(categoryId, newColapsada);
    }
    if (newOrdem != null) {
      await _supabaseService.updateCategoryOrder(categoryId, newOrdem);
    }
    debugPrint('SyncService: Updated category $categoryId');
  }

  /// Processes a deleteCategory operation.
  Future<void> _processDeleteCategory(PendingOperation operation) async {
    final payload = operation.payload;
    final categoryId = payload['categoryId'] as String;

    // Skip operations with invalid (non-UUID) category IDs — these were created
    // before UUID generation was introduced and cannot be synced.
    if (!_isValidUuid(categoryId)) {
      debugPrint(
        'SyncService: Skipping deleteCategory with invalid categoryId "$categoryId" (not a UUID)',
      );
      return;
    }

    await _supabaseService.deleteCategory(categoryId);
    debugPrint('SyncService: Deleted category $categoryId');
  }

  /// Processes a createItem operation.
  Future<void> _processCreateItem(PendingOperation operation) async {
    final payload = operation.payload;
    final listId = payload['listId'] as String;

    // Skip operations with invalid (non-UUID) list IDs.
    if (!_isValidUuid(listId)) {
      debugPrint(
        'SyncService: Skipping createItem with invalid listId "$listId" (not a UUID)',
      );
      return;
    }

    // Operações antigas na fila podem conter o ID virtual "sem-categoria"
    final categoryId = normalizeCategoryId(payload['categoryId'] as String?);
    final nome = payload['nome'] as String;
    final quantidadeCompra = (payload['quantidadeCompra'] as num).toDouble();
    final unidadeCompra = payload['unidadeCompra'] as String;
    final precoCentavos = payload['precoCentavos'] as int;
    final unidadePreco = payload['unidadePreco'] as String;
    final totalCentavos = payload['totalCentavos'] as int;
    final completo = payload['completo'] as bool;
    final origem = payload['origem'] as String;
    final ordem = payload['ordem'] as int;
    final completoEmStr = payload['completoEm'] as String?;
    final completoEm = completoEmStr != null
        ? DateTime.parse(completoEmStr)
        : null;

    final id = operation.targetId!;
    await _supabaseService.insertItem(
      id: id,
      listId: listId,
      categoryId: categoryId,
      nome: nome,
      quantidadeCompra: quantidadeCompra,
      unidadeCompra: unidadeCompra,
      precoCentavos: precoCentavos,
      unidadePreco: unidadePreco,
      fatorConversao: ShoppingItem.conversionFactor(
        unidadeCompra,
        unidadePreco,
      ),
      totalCentavos: totalCentavos,
      completo: completo,
      origem: origem,
      ordem: ordem,
      completoEm: completoEm,
    );
    debugPrint('SyncService: Created item $id in list $listId');
  }

  /// Processes an updateItem operation.
  Future<void> _processUpdateItem(PendingOperation operation) async {
    final payload = operation.payload;
    final itemId = payload['itemId'] as String;

    // Skip operations with invalid (non-UUID) item IDs.
    if (!_isValidUuid(itemId)) {
      debugPrint(
        'SyncService: Skipping updateItem with invalid itemId "$itemId" (not a UUID)',
      );
      return;
    }

    final nome = payload['nome'] as String?;
    final categoryId = payload['categoryId'] as String?;
    final quantidadeCompra = (payload['quantidadeCompra'] as num?)?.toDouble();
    final unidadeCompra = payload['unidadeCompra'] as String?;
    final precoCentavos = payload['precoCentavos'] as int?;
    final unidadePreco = payload['unidadePreco'] as String?;
    final totalCentavos = payload['totalCentavos'] as int?;
    final completo = payload['completo'] as bool?;
    final completoEmStr = payload['completoEm'] as String?;
    final completoEm = completoEmStr != null
        ? DateTime.parse(completoEmStr)
        : null;
    final origem = payload['origem'] as String?;
    final ordem = payload['ordem'] as int?;

    await _supabaseService.updateItem(
      itemId: itemId,
      nome: nome,
      categoryId: categoryId,
      // Presente e nulo: o item foi movido para "Sem categoria"
      restore: payload['restaurar'] as bool? ?? false,
      clearCategory: payload.containsKey('categoryId') && categoryId == null,
      quantidadeCompra: quantidadeCompra,
      unidadeCompra: unidadeCompra,
      precoCentavos: precoCentavos,
      unidadePreco: unidadePreco,
      fatorConversao: (payload['fatorConversao'] as num?)?.toDouble(),
      totalCentavos: totalCentavos,
      completo: completo,
      completoEm: completoEm,
      origem: origem,
      ordem: ordem,
    );
    debugPrint('SyncService: Updated item $itemId');
  }

  /// Processes a deleteItem operation (soft delete via `removido_em`).
  Future<void> _processDeleteItem(PendingOperation operation) async {
    final payload = operation.payload;
    final itemId = payload['itemId'] as String;

    // Skip operations with invalid (non-UUID) item IDs.
    if (!_isValidUuid(itemId)) {
      debugPrint(
        'SyncService: Skipping deleteItem with invalid itemId "$itemId" (not a UUID)',
      );
      return;
    }

    await _supabaseService.softDeleteItem(itemId);
    debugPrint('SyncService: Soft-deleted item $itemId');
  }

  /// Handles connectivity change events.
  void _onConnectivityChanged(List<ConnectivityResult> results) {
    final result = results.isNotEmpty ? results.last : ConnectivityResult.none;
    debugPrint('SyncService: Connectivity changed to ${result.name}');
    if (result != ConnectivityResult.none) unawaited(processQueue());
  }

  /// Atualiza as contagens e avisa a interface.
  Future<void> _refreshCounts() async {
    final queue = await _loadUserQueue();
    if (_isDisposed) return;
    final failed = queue.where((op) => op.hasFailed);
    _failedCount = failed.length;
    _pendingCount = queue.length - _failedCount;
    _lastError = failed.isEmpty ? null : failed.first.error;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _retryTimer?.cancel();
    _connectivitySub?.cancel();
    super.dispose();
  }
}

/// Represents the current sync status.
enum SyncStatusState { idle, syncing, error }
