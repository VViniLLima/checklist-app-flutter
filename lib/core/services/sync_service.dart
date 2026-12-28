import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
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

/// Service responsible for managing offline-to-online sync of shopping list operations.
///
/// Listens to connectivity changes and processes the pending operations queue
/// sequentially when the device comes back online.
class SyncService extends ChangeNotifier {
  static const int maxRetries = 3;

  final SyncQueueRepository _queueRepo;
  final dynamic _supabaseService; // Use dynamic to allow mocking in tests
  final Connectivity _connectivity;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _isProcessing = false;

  /// Conta conectada. Só as operações dela são enviadas.
  String? _currentUserId;

  SyncStatusState _status = SyncStatusState.idle;
  int _pendingCount = 0;
  String? _lastError;

  // Getters for UI
  SyncStatusState get status => _status;
  int get pendingCount => _pendingCount;
  String? get lastError => _lastError;

  SyncService({
    required SyncQueueRepository queueRepo,
    required dynamic supabaseService,
    Connectivity? connectivity,
  }) : _queueRepo = queueRepo,
       _supabaseService = supabaseService,
       _connectivity = connectivity ?? Connectivity();

  /// Initializes the service and starts listening to connectivity changes.
  Future<void> initialize() async {
    await _updatePendingCount();
    _connectivitySub = _connectivity.onConnectivityChanged.listen(
      _onConnectivityChanged,
    );
  }

  /// Informa a conta conectada (nulo ao sair) e envia o que ela tem pendente.
  ///
  /// Operações de outras contas usadas no aparelho ficam na fila até o próximo
  /// login delas: o banco as recusaria com a sessão atual.
  void setCurrentUser(String? userId) {
    if (_currentUserId == userId) return;
    _currentUserId = userId;
    unawaited(_updatePendingCount());
    if (userId != null) unawaited(processQueue());
  }

  /// Operações que a conta conectada pode enviar, em ordem.
  Future<List<PendingOperation>> _loadSendableQueue() async {
    final userId = _currentUserId;
    if (userId == null) return [];
    return (await _queueRepo.loadQueue())
        .where((op) => op.ownerId == null || op.ownerId == userId)
        .toList();
  }

  /// Enqueues a new operation for sync.
  Future<void> enqueue(PendingOperation operation) => enqueueAll([operation]);

  /// Enqueues several operations for sync, preserving their order.
  Future<void> enqueueAll(List<PendingOperation> operations) async {
    if (operations.isEmpty) return;
    await _queueRepo.enqueueAll([
      for (final op in operations)
        op.ownerId == null ? op.copyWith(ownerId: _currentUserId) : op,
    ]);
    await _updatePendingCount();
    for (final operation in operations) {
      debugPrint(
        'SyncService: Enqueued operation ${operation.id} (${operation.type})',
      );
    }

    // If we're online, try to process immediately
    final results = await _connectivity.checkConnectivity();
    final isOnline =
        results.isNotEmpty && results.last != ConnectivityResult.none;
    if (isOnline) {
      unawaited(processQueue());
    }
  }

  /// Processes all pending operations in the queue sequentially.
  Future<void> processQueue() async {
    if (_isProcessing) {
      debugPrint('SyncService: Already processing queue, skipping');
      return;
    }
    if (_currentUserId == null) return;

    final results = await _connectivity.checkConnectivity();
    final isOnline =
        results.isNotEmpty && results.last != ConnectivityResult.none;
    if (!isOnline) {
      debugPrint('SyncService: Offline, skipping queue processing');
      return;
    }
    // Another call may have started while connectivity was being checked
    if (_isProcessing) return;

    _isProcessing = true;
    _setStatus(SyncStatusState.syncing);
    _lastError = null;

    try {
      var queue = await _loadSendableQueue();
      debugPrint('SyncService: Processing ${queue.length} pending operations');

      // Reads the queue again after each operation, so that operations enqueued
      // in the meantime are processed too.
      while (queue.isNotEmpty) {
        final operation = queue.first;
        try {
          await _processOperation(operation);
          await _queueRepo.remove(operation.id);
          await _updatePendingCount();
          debugPrint(
            'SyncService: Successfully synced operation ${operation.id}',
          );
          queue = await _loadSendableQueue();
        } catch (e) {
          debugPrint(
            'SyncService: Failed to sync operation ${operation.id}: $e',
          );

          if (operation.retryCount >= maxRetries) {
            // Max retries reached, mark as permanently failed
            _lastError = 'Falha ao sincronizar: ${operation.type.name}';
            _setStatus(SyncStatusState.error);
            debugPrint(
              'SyncService: Max retries reached for ${operation.id}, marking as failed',
            );
            // Remove from queue so we don't keep retrying
            await _queueRepo.remove(operation.id);
            await _updatePendingCount();
            // Keep the error status so the failure is not hidden
          } else {
            // Increment retry count and re-enqueue
            await _queueRepo.updateRetryCount(
              operation.id,
              operation.retryCount + 1,
            );
            debugPrint(
              'SyncService: Incremented retry count for ${operation.id} to ${operation.retryCount + 1}',
            );
            // Reset status to idle since we'll retry on next connectivity event
            _setStatus(SyncStatusState.idle);
          }
          // Stop processing on first error to avoid cascading failures
          break;
        }
      }

      // If we processed everything without errors, go back to idle
      final remainingQueue = await _loadSendableQueue();
      if (remainingQueue.isEmpty && _status != SyncStatusState.error) {
        _setStatus(SyncStatusState.idle);
      }
    } finally {
      _isProcessing = false;
    }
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

  /// ID of the record to create. Operations enqueued by older versions stored it
  /// as `tempId`, and the local data still uses that value.
  String _recordId(Map<String, dynamic> payload) =>
      (payload['id'] ?? payload['tempId']) as String;

  /// Processes a createList operation.
  Future<void> _processCreateList(PendingOperation operation) async {
    final payload = operation.payload;
    final id = _recordId(payload);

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

    final id = _recordId(payload);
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

    final id = _recordId(payload);
    await _supabaseService.insertItem(
      id: id,
      listId: listId,
      categoryId: categoryId,
      nome: nome,
      quantidadeCompra: quantidadeCompra,
      unidadeCompra: unidadeCompra,
      precoCentavos: precoCentavos,
      unidadePreco: unidadePreco,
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
      quantidadeCompra: quantidadeCompra,
      unidadeCompra: unidadeCompra,
      precoCentavos: precoCentavos,
      unidadePreco: unidadePreco,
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
    if (result != ConnectivityResult.none && !_isProcessing) {
      unawaited(processQueue());
    }
  }

  /// Updates the pending count from the repository.
  Future<void> _updatePendingCount() async {
    final queue = await _loadSendableQueue();
    _pendingCount = queue.length;
    notifyListeners();
  }

  /// Updates the sync status and notifies listeners.
  void _setStatus(SyncStatusState newStatus) {
    _status = newStatus;
    notifyListeners();
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }
}

/// Represents the current sync status.
enum SyncStatusState { idle, syncing, error }
