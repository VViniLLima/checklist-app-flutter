import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../models/category.dart' as models;
import '../models/item_sort.dart';
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';
import '../models/pending_operation.dart';
import '../data/list_content_copy.dart';
import '../data/shopping_repository.dart';
import '../../../core/services/user_identity_service.dart';
import '../../../core/services/sync_service.dart';
import '../services/supabase_list_service.dart';
import '../services/cloud_merge.dart';
import '../services/cloud_reconciliation.dart';
import '../services/sync_operations.dart';
import '../services/item_suggestions.dart';

const _uuid = Uuid();

/// Result object returned by [addShoppingList].
///
/// Contains the list ID and a flag indicating whether the operation
/// was queued for offline sync (i.e., Supabase failed and the operation
/// will be retried when connectivity is restored).
class AddListResult {
  final String id;
  final bool wasQueuedForSync;

  const AddListResult({required this.id, required this.wasQueuedForSync});
}

/// Result object returned by [addCategory].
///
/// Contains the category ID and a flag indicating whether the operation
/// was queued for offline sync (i.e., Supabase failed and the operation
/// will be retried when connectivity is restored).
class AddCategoryResult {
  final String id;
  final bool wasQueuedForSync;

  const AddCategoryResult({required this.id, required this.wasQueuedForSync});
}

/// Resultado de [ShoppingListController.refreshFromCloud].
enum CloudRefreshResult {
  updated,

  /// Sem usuário autenticado.
  signedOut,
  offline,

  /// Há alterações deste aparelho que ainda não chegaram à nuvem.
  pending,
  failed,
}

/// Controller principal que gerencia o estado da lista de compras
///
/// Implementa todas as regras de negócio:
/// - Gerenciar múltiplas listas de compras
/// - Adicionar/remover categorias e itens
/// - Marcar/desmarcar itens (com reordenação automática)
/// - Colapsar/expandir categorias
/// - Persistir mudanças automaticamente
/// - Isolar dados por owner (guest ou autenticado)
class ShoppingListController extends ChangeNotifier {
  final ShoppingRepository _repository;
  final UserIdentityService _userIdentityService;

  // Optional Supabase integration — only active for authenticated users
  SupabaseListService? _supabaseListService;
  String? _authenticatedUserId;

  // Optional sync service for offline-to-online sync
  SyncService? _syncService;

  List<ShoppingList> _shoppingLists = [];
  String? _activeListId;
  List<models.Category> _categories = [];
  List<ShoppingItem> _items = [];
  bool _isLoading = true;

  /// Dono das listas carregadas (ou em carregamento).
  String? _loadedOwnerId;

  /// Carregamentos em sequência, para que um não sobrescreva o outro.
  Future<void> _pendingLoad = Future.value();

  ShoppingListController(this._repository, this._userIdentityService);

  /// Called from [main.dart] whenever auth state changes.
  ///
  /// Pass [null] for both arguments when the user signs out.
  void setSupabaseContext(
    SupabaseListService? service,
    String? authenticatedUserId,
  ) {
    _supabaseListService = service;
    _authenticatedUserId = authenticatedUserId;
    _syncService?.setCurrentUser(authenticatedUserId);
  }

  /// Called from [main.dart] to inject the sync service.
  void setSyncService(SyncService? service) {
    _syncService = service;
    service?.onConflict = () => unawaited(refreshFromCloud());
    service?.setCurrentUser(_authenticatedUserId);
  }

  /// Se as alterações devem ser enviadas ao Supabase (há usuário autenticado).
  bool get _isCloudEnabled =>
      _supabaseListService != null &&
      _authenticatedUserId != null &&
      _authenticatedUserId!.isNotEmpty;

  /// Coloca as alterações na fila de envio, se houver usuário autenticado.
  ///
  /// Retorna verdadeiro se elas ficaram esperando a conexão voltar.
  Future<bool> _sync(List<PendingOperation> operations) async {
    final listId = _activeListId;
    final syncService = _syncService;
    if (!_isCloudEnabled || syncService == null || operations.isEmpty) {
      return false;
    }
    // Informa a lista de cada alteração, para que a finalização espere por elas
    return !await syncService.enqueueAll([
      for (final op in operations)
        op.type == PendingOperationType.createList ||
                op.payload.containsKey('listId')
            ? op
            : op.copyWith(payload: {...op.payload, 'listId': listId}),
    ]);
  }

  // ==================== Leitura da nuvem ====================

  Future<CloudRefreshResult>? _refreshing;
  int _cloudVersion = 0;

  /// Se as listas estão sendo buscadas na nuvem.
  bool get isRefreshing => _refreshing != null;

  /// Aumenta quando os dados do aparelho são substituídos pelos da nuvem.
  /// Telas que guardam totais devem recalculá-los.
  int get cloudVersion => _cloudVersion;

  /// Atualiza as listas do aparelho com as da nuvem.
  ///
  /// O que ainda não foi enviado é aplicado sobre os dados da nuvem, e nada é
  /// trocado se o usuário alterar algo durante a leitura. Assim, uma alteração
  /// local nunca é substituída por uma versão antiga.
  Future<CloudRefreshResult> refreshFromCloud() {
    if (_refreshing case final current?) return current;
    if (!_isCloudEnabled || _syncService == null) {
      return Future.value(CloudRefreshResult.signedOut);
    }
    return _refreshing = _refreshFromCloud();
  }

  Future<CloudRefreshResult> _refreshFromCloud() async {
    // Garante que `_refreshing` já foi definido ao terminar
    await _pendingLoad;
    notifyListeners();
    try {
      for (var attempt = 0; attempt < 4; attempt++) {
        final result = await _tryRefresh();
        if (result != null) return result;
      }
      return CloudRefreshResult.pending;
    } catch (e) {
      debugPrint('Erro ao ler as listas da nuvem: $e');
      return CloudRefreshResult.failed;
    } finally {
      _refreshing = null;
      notifyListeners();
    }
  }

  /// Retorna nulo se algo mudou no meio do caminho e é preciso repetir.
  Future<CloudRefreshResult?> _tryRefresh() async {
    final sync = _syncService!;
    final service = _supabaseListService;
    final userId = _authenticatedUserId;
    if (!_isCloudEnabled || service == null || userId == null) {
      return CloudRefreshResult.signedOut;
    }
    final load = _pendingLoad;
    await load;

    if (!await sync.isOnline()) return CloudRefreshResult.offline;
    // Sem isto, compras que só existem no aparelho seriam apagadas
    if (!await _sendMissingHistory()) return CloudRefreshResult.failed;
    await sync.processQueue();

    final changeCount = sync.changeCount;
    // Lida antes da nuvem: o que for enviado durante a leitura pode não estar
    // nela, e aplicar de novo o que já está não muda o resultado
    final pending = await sync.unsentOperations();

    final lists = List.of(_shoppingLists);
    final categories = List.of(_categories);
    final items = List.of(_items);
    final contents = {
      for (final list in lists)
        list.id: (
          categories: await _repository.loadCategories(list.id),
          items: await _repository.loadItems(list.id),
        ),
    };

    final reconciledKey = _reconciledKey(userId);
    final isReconciled = _repository.prefs.getBool(reconciledKey) ?? false;
    // A conferência inicial compara o aparelho com a nuvem já em dia
    if (!isReconciled && pending.isNotEmpty) return CloudRefreshResult.pending;
    final cloud = await service
        .fetchAccount(includeRemoved: !isReconciled)
        .timeout(const Duration(seconds: 30));

    bool hasChanged() =>
        sync.changeCount != changeCount ||
        _authenticatedUserId != userId ||
        _loadedOwnerId != userId ||
        !identical(_pendingLoad, load) ||
        !listEquals(_shoppingLists, lists) ||
        !listEquals(_categories, categories) ||
        !listEquals(_items, items);
    if (hasChanged()) return null;

    if (!isReconciled) {
      await _repository.backup('backup_before_cloud_read_$userId');
      if (hasChanged()) return null;
      final operations = reconcileOperations(
        lists: lists,
        contents: contents,
        cloud: cloud,
        userId: userId,
      );
      await sync.enqueueAll(operations);
      await _repository.prefs.setBool(reconciledKey, true);
      // Lê de novo depois que as correções chegarem ao banco
      return null;
    }

    final merged = mergePendingOperations(
      cloud: cloud,
      pending: pending,
      localLists: lists,
      localContents: contents,
    );
    await _applyCloud(merged, userId, lists, contents);
    await sync.resolveConflicts(
      obsoleteIds: merged.obsoleteIds,
      corrected: merged.corrected,
      lost: merged.lost,
    );
    return CloudRefreshResult.updated;
  }

  /// Substitui os dados do aparelho. Até o `await` final tudo é síncrono, para
  /// que nenhuma alteração do usuário ocorra no meio.
  Future<void> _applyCloud(
    MergedAccount cloud,
    String userId,
    List<ShoppingList> localLists,
    Map<String, ListContent> localContents,
  ) {
    final previous = {for (final list in localLists) list.id: list};
    final lists = [
      for (final list in cloud.lists)
        switch (previous[list.id]) {
          final local? when local.lastModifiedAt.isAfter(list.lastModifiedAt) =>
            list.copyWith(lastModifiedAt: local.lastModifiedAt),
          _ => list,
        },
    ];

    // "Sem categoria" só existe no aparelho
    final contents = {
      for (final MapEntry(key: id, value: content) in cloud.contents.entries)
        id: (
          categories: [
            localContents[id]?.categories
                    .where((c) => c.id == semCategoriaId)
                    .firstOrNull ??
                models.Category(id: semCategoriaId, name: 'Sem categoria'),
            ...content.categories,
          ],
          items: content.items,
        ),
    };

    _shoppingLists = lists;
    // Se a lista aberta foi excluída em outro aparelho, nenhuma fica ativa, para
    // que o usuário não altere outra lista sem perceber
    _activeListId ??= lists.firstOrNull?.id;
    final active = contents[_activeListId];
    if (active == null) _activeListId = null;
    _categories = List.of(active?.categories ?? const []);
    _items = List.of(active?.items ?? const []);
    _cloudVersion++;

    final saving = _repository.replaceOwnerData(userId, lists, contents);
    notifyListeners();
    return saving;
  }

  // ==================== Getters ====================

  bool get isLoading => _isLoading;
  List<ShoppingList> get shoppingLists => List.unmodifiable(_shoppingLists);

  List<ShoppingList> get activeLists =>
      _shoppingLists.where((list) => !list.isCompleted).toList();

  List<ShoppingList> get completedLists =>
      _shoppingLists.where((list) => list.isCompleted).toList()..sort(
        (a, b) => (b.purchaseDate ?? b.createdAt).compareTo(
          a.purchaseDate ?? a.createdAt,
        ),
      );

  String? get activeListId => _activeListId;
  ShoppingList? get activeList {
    if (_activeListId == null) return null;
    try {
      return _shoppingLists.firstWhere((list) => list.id == _activeListId);
    } catch (e) {
      return null;
    }
  }

  List<models.Category> get categories =>
      List.unmodifiable(_categories.where((cat) => cat.id != 'sem-categoria'));
  List<ShoppingItem> get allItems => List.unmodifiable(_items);

  int get totalItemsCount => ShoppingItem.getTotalCount(_items);
  int get checkedItemsCount => ShoppingItem.getCompletedCount(_items);
  double get estimatedTotal => _items
      .where((item) => item.totalValue > 0)
      .fold(0.0, (sum, item) => sum + item.totalValue);
  double get cartTotal => _items
      .where((item) => item.isChecked && item.totalValue > 0)
      .fold(0.0, (sum, item) => sum + item.totalValue);
  double get progressRatio =>
      totalItemsCount == 0 ? 0.0 : checkedItemsCount / totalItemsCount;

  /// Retorna itens de uma categoria específica, ordenados conforme regras:
  /// - Itens NÃO marcados primeiro (na ordem escolhida em [itemSort])
  /// - Itens marcados no final (ordenados por checkedAt)
  ///
  /// Aceita nulo ou o ID virtual [semCategoriaId] para itens sem categoria.
  List<ShoppingItem> getItemsByCategory(String? categoryId) {
    final searchId = normalizeCategoryId(categoryId);
    final categoryItems = _items
        .where((item) => item.categoryId == searchId)
        .toList();

    return _sortItems(categoryItems);
  }

  /// Ordem escolhida para os itens da lista aberta.
  ItemSort get itemSort => activeList?.itemSort ?? ItemSort.oldest;

  /// Itens não marcados na ordem escolhida para a lista, seguidos dos marcados,
  /// na ordem em que foram marcados.
  List<ShoppingItem> _sortItems(List<ShoppingItem> items) {
    final unchecked = items.where((item) => !item.isChecked).toList();
    final checked = items.where((item) => item.isChecked).toList();

    final sort = itemSort;
    final names = {
      if (sort == ItemSort.nameAsc || sort == ItemSort.nameDesc)
        for (final item in unchecked) item.id: normalizeName(item.name),
    };
    unchecked.sort((a, b) {
      final order = switch (sort) {
        ItemSort.oldest => 0,
        ItemSort.newest => b.createdAt.compareTo(a.createdAt),
        ItemSort.nameAsc => names[a.id]!.compareTo(names[b.id]!),
        ItemSort.nameDesc => names[b.id]!.compareTo(names[a.id]!),
        ItemSort.manual => a.ordemDb.compareTo(b.ordemDb),
      };
      return order != 0 ? order : a.createdAt.compareTo(b.createdAt);
    });

    // Ordena marcados por data em que foram marcados
    checked.sort((a, b) {
      if (a.checkedAt == null && b.checkedAt == null) {
        return a.createdAt.compareTo(b.createdAt);
      }
      if (a.checkedAt == null) return 1;
      if (b.checkedAt == null) return -1;
      return a.checkedAt!.compareTo(b.checkedAt!);
    });

    return [...unchecked, ...checked];
  }

  // ==================== Listas de visitante ====================

  static const _defaultListName = 'Lista de compras 1';

  List<ShoppingList> _guestLists = const [];

  /// Listas criadas sem conta neste aparelho que podem ir para a conta
  /// conectada. Vazia para visitantes.
  List<ShoppingList> get guestLists => List.unmodifiable(_guestLists);

  /// Se é preciso perguntar sobre [guestLists]: o usuário ainda não recusou
  /// nesta conta.
  bool get shouldAskAboutGuestLists =>
      !_isLoading &&
      _isCloudEnabled &&
      _guestLists.isNotEmpty &&
      !(_repository.prefs.getBool(_declinedKey(_authenticatedUserId!)) ??
          false);

  static String _declinedKey(String userId) => 'guest_lists_declined_$userId';

  /// Mantém as listas no modo visitante e não pergunta mais nesta conta.
  Future<void> declineGuestLists() async {
    final userId = _authenticatedUserId;
    if (userId == null) return;
    await _repository.prefs.setBool(_declinedKey(userId), true);
    notifyListeners();
  }

  Future<void> _findGuestLists(String ownerId) async {
    final guestId = _userIdentityService.guestId;
    _guestLists = const [];
    if (!_userIdentityService.isAuthenticated || guestId == null) return;

    final found = <ShoppingList>[];
    var hasContent = false;
    for (final list in await _repository.loadShoppingLists(guestId)) {
      final isEmpty =
          !list.isCompleted &&
          (await _repository.loadItems(list.id)).isEmpty &&
          (await _repository.loadCategories(
            list.id,
          )).every((c) => c.id == semCategoriaId);
      // A lista criada pelo app e nunca usada fica com o visitante
      if (isEmpty && list.name == _defaultListName) continue;
      found.add(list);
      hasContent = hasContent || !isEmpty;
    }
    if (hasContent && ownerId == _userIdentityService.currentOwnerId) {
      _guestLists = found;
    }
  }

  /// Passa [guestLists] para a conta conectada e as envia à nuvem.
  ///
  /// Retorna quantas foram, ou nulo se não foi possível.
  Future<int?> importGuestLists() async {
    final userId = _authenticatedUserId;
    if (!_isCloudEnabled || _syncService == null || userId == null) return null;

    int? moved;
    // Junto com os carregamentos, para que a leitura da nuvem espere por isto
    await (_pendingLoad = _pendingLoad.then((_) async {
      if (_loadedOwnerId != userId) return;
      try {
        moved = await _importGuestLists(userId);
      } catch (e) {
        debugPrint('Erro ao levar as listas de visitante: $e');
      }
    }));
    notifyListeners();
    return moved;
  }

  Future<int> _importGuestLists(String userId) async {
    final guestLists = _guestLists;
    final existing = {for (final list in _shoppingLists) list.id};
    final operations = <PendingOperation>[
      for (final list in guestLists)
        if (!existing.contains(list.id)) ...[
          ...uploadListOperations(
            list: list,
            categories: await _repository.loadCategories(list.id),
            items: await _repository.loadItems(list.id),
            userId: userId,
          ),
          if (list.isCompleted) finalizeListOperation(list),
        ],
    ];
    // Na fila antes de mudar de dono: se o app fechar no meio, as listas
    // continuam com o visitante e repetir não duplica nada. Na ordem inversa,
    // a leitura da nuvem as apagaria.
    await _syncService!.enqueueAll([
      for (final op in operations) op.copyWith(ownerId: userId),
    ]);
    // Aparelho e memória mudam juntos, sem `await` entre os dois: salvar outra
    // lista no meio apagaria as que acabaram de chegar
    final saving = _repository.moveLists(
      {for (final list in guestLists) list.id},
      _userIdentityService.guestId!,
      userId,
    );

    // A conta pode ter mudado enquanto isso
    if (_loadedOwnerId == userId) {
      _guestLists = const [];
      _shoppingLists = [
        ..._shoppingLists,
        for (final list in guestLists)
          if (!existing.contains(list.id)) list.copyWith(ownerId: userId),
      ];
      _cloudVersion++;
      if (_activeListId == null) await _loadActiveListForOwner();
    }
    await saving;
    return guestLists.length;
  }

  // ==================== Inicialização ====================

  /// Carrega dados salvos do repositório
  Future<void> initialize() {
    _loadedOwnerId = _userIdentityService.currentOwnerId;
    return _pendingLoad = _pendingLoad.then((_) => _initialize());
  }

  /// Recarrega os dados do owner atual
  Future<void> reloadForOwner() {
    _loadedOwnerId = _userIdentityService.currentOwnerId;
    return _pendingLoad = _pendingLoad.then((_) => _reloadForOwner());
  }

  /// Recarrega apenas se o owner mudou desde o último carregamento
  /// (login, logout ou troca de conta)
  Future<void> reloadIfOwnerChanged() async {
    if (_loadedOwnerId == _userIdentityService.currentOwnerId) return;
    await reloadForOwner();
  }

  Future<void> _initialize() async {
    _isLoading = true;
    notifyListeners();

    try {
      final ownerId = _userIdentityService.currentOwnerId;

      // Migrate ownerless lists first
      await _repository.migrateOwnerlessLists(ownerId);

      // Check if old migration is needed
      if (await _repository.needsMigration()) {
        final migratedList = await _repository.migrateOldData(ownerId);
        if (migratedList != null) {
          _shoppingLists = [migratedList];
          _activeListId = migratedList.id;
        }
      } else {
        _shoppingLists = await _repository.loadShoppingLists(ownerId);
        _activeListId = _repository.loadActiveListId();
      }

      // Visitantes começam com uma lista pronta. Para usuários autenticados,
      // ela seria enviada à conta a cada nova instalação.
      if (_shoppingLists.isEmpty && !_userIdentityService.isAuthenticated) {
        final defaultList = ShoppingList(
          id: _uuid.v4(),
          name: _defaultListName,
          ownerId: ownerId,
          createdAt: DateTime.now(),
          lastModifiedAt: DateTime.now(),
        );
        _shoppingLists = [defaultList];
        _activeListId = defaultList.id;
        await _repository.saveShoppingLists(_shoppingLists, ownerId);
      }

      await _skipReconciliationIfEmpty(ownerId);
      await _findGuestLists(ownerId);
      await _loadActiveListForOwner();
    } catch (e) {
      debugPrint('Erro ao carregar dados: $e');
      _shoppingLists = [];
      _categories = [];
      _items = [];
    }

    _isLoading = false;
    notifyListeners();
    unawaited(refreshFromCloud());
  }

  static String _reconciledKey(String userId) => 'cloud_reconciled_$userId';

  /// Dispensa a conferência inicial em um aparelho sem listas da conta.
  ///
  /// Ela corrige o que versões antigas deixaram de enviar, e aqui não há nada
  /// delas. Feita depois, excluiria da nuvem o que outro aparelho criou.
  Future<void> _skipReconciliationIfEmpty(String ownerId) async {
    if (_userIdentityService.isAuthenticated && _shoppingLists.isEmpty) {
      await _repository.prefs.setBool(_reconciledKey(ownerId), true);
    }
  }

  /// Garante que a lista ativa pertence ao owner atual e carrega seus dados
  Future<void> _loadActiveListForOwner() async {
    if (!_shoppingLists.any((list) => list.id == _activeListId)) {
      _activeListId = _shoppingLists.isEmpty ? null : _shoppingLists.first.id;
      _categories = [];
      _items = [];
    }

    if (_activeListId != null) {
      await _repository.saveActiveListId(_activeListId!);
      await _loadListData(_activeListId!);
    }
  }

  Future<void> _reloadForOwner() async {
    _isLoading = true;
    notifyListeners();

    try {
      final ownerId = _userIdentityService.currentOwnerId;

      // Migrate ownerless lists first
      await _repository.migrateOwnerlessLists(ownerId);

      // Load lists for the new owner
      _shoppingLists = await _repository.loadShoppingLists(ownerId);

      await _skipReconciliationIfEmpty(ownerId);
      await _findGuestLists(ownerId);
      await _loadActiveListForOwner();
    } catch (e) {
      debugPrint('Erro ao recarregar dados: $e');
      _shoppingLists = [];
      _categories = [];
      _items = [];
      _activeListId = null;
    }

    _isLoading = false;
    notifyListeners();
    unawaited(refreshFromCloud());
  }

  /// Carrega dados de uma lista específica
  Future<void> _loadListData(String listId) async {
    _categories = await _repository.loadCategories(listId);
    _items = await _repository.loadItems(listId);

    // Ensure "Sem categoria" exists and then normalize sortOrder values
    _ensureSemCategoriaExists();
    await _normalizeCategorySortOrdersIfNeeded();
  }

  /// Normaliza o campo sortOrder das categorias com base na ordem atual
  /// Se detectar valores duplicados ou não-ordenados (ex: dados migrados),
  /// reatribui valores sequenciais (0,1,2...) preservando a ordem atual.
  Future<void> _normalizeCategorySortOrdersIfNeeded() async {
    if (_activeListId == null) return;

    final orders = <int>{};
    var hasDuplicates = false;
    for (final cat in _categories) {
      if (orders.contains(cat.sortOrder)) {
        hasDuplicates = true;
        break;
      }
      orders.add(cat.sortOrder);
    }

    if (!hasDuplicates) return;

    // Re-sequence based on current order
    _categories = List.generate(
      _categories.length,
      (i) => _categories[i].copyWith(sortOrder: i),
    );
    await _repository.saveCategories(_activeListId!, _categories);
  }

  void _ensureSemCategoriaExists() {
    const semCategoriaId = 'sem-categoria';
    final semCategoriaExists = _categories.any(
      (cat) => cat.id == semCategoriaId,
    );
    if (!semCategoriaExists) {
      // Create virtual sem-categoria for local UI purposes only
      // The database will handle the actual category creation via triggers
      final semCategoria = models.Category(
        id: semCategoriaId,
        name: 'Sem categoria',
        sortOrder: 0, // Always first
        corHex: '#E3F2FD',
        isCollapsed: false,
        colorValue: 0xFFE3F2FD,
      );

      _categories.insert(0, semCategoria); // Insert at beginning

      if (_activeListId != null) {
        // Save local representation
        _repository.saveCategories(_activeListId!, _categories);

        // Database will automatically create sem-categoria when needed
        // via the get_or_create_sem_categoria function triggered by insert operations
        debugPrint(
          'Virtual sem-categoria created locally; DB category will be created on first item insertion',
        );
      }
    }
  }

  /// Get the "Sem categoria" category
  models.Category? get semCategoria {
    const semCategoriaId = 'sem-categoria';
    try {
      return _categories.firstWhere((cat) => cat.id == semCategoriaId);
    } catch (e) {
      return null;
    }
  }

  // ==================== Shopping Lists ====================

  /// Adiciona nova lista de compras.
  ///
  /// Inserts locally first (optimistic), then queues the change for Supabase
  /// when the user is authenticated, using the same ID.
  ///
  /// Returns an [AddListResult] containing the list ID and a flag indicating
  /// whether the operation was queued for offline sync (i.e., Supabase failed).
  Future<AddListResult> addShoppingList(String name) async {
    final ownerId = _userIdentityService.currentOwnerId;
    final now = DateTime.now();

    final newList = ShoppingList(
      id: _uuid.v4(),
      name: name,
      ownerId: ownerId,
      createdAt: now,
      lastModifiedAt: now,
    );

    // --- Optimistic local add ---
    _shoppingLists.add(newList);
    await _repository.saveShoppingLists(_shoppingLists, ownerId);
    notifyListeners();

    final wasQueued = await _sync([
      createListOperation(newList, userId: _authenticatedUserId ?? ''),
    ]);
    return AddListResult(id: newList.id, wasQueuedForSync: wasQueued);
  }

  /// Define a lista ativa e carrega seus dados
  Future<void> setActiveList(String listId) async {
    if (_activeListId == listId) return;

    _activeListId = listId;
    await _repository.saveActiveListId(listId);
    await _loadListData(listId);
    notifyListeners();
  }

  /// Renomeia uma lista de compras existente
  ///
  /// Updates locally first (optimistic), then queues the change for Supabase
  /// when the user is authenticated. On success, the name is synced to the DB.
  /// On error, the local name is kept (graceful degradation) and the operation
  /// is enqueued for later sync.
  Future<void> renameShoppingList(String listId, String newName) async {
    final index = _shoppingLists.indexWhere((list) => list.id == listId);
    if (index == -1) return;

    _shoppingLists[index] = _shoppingLists[index].copyWith(
      name: newName,
      lastModifiedAt: DateTime.now(),
    );
    await _repository.saveShoppingLists(
      _shoppingLists,
      _userIdentityService.currentOwnerId,
    );
    notifyListeners();

    await _sync([
      syncOperation(PendingOperationType.renameList, {
        'listId': listId,
        'newName': newName,
      }),
    ]);
  }

  /// Alterna o estado de favorito de uma lista
  Future<void> toggleFavorite(String listId) async {
    final index = _shoppingLists.indexWhere((list) => list.id == listId);
    if (index == -1) return;

    final current = _shoppingLists[index].isFavorite;
    _shoppingLists[index] = _shoppingLists[index].copyWith(
      isFavorite: !current,
    );
    await _repository.saveShoppingLists(
      _shoppingLists,
      _userIdentityService.currentOwnerId,
    );
    notifyListeners();

    await _sync([
      syncOperation(PendingOperationType.updateList, {
        'listId': listId,
        'favorita': !current,
      }),
    ]);
  }

  // ==================== Ordem dos itens ====================

  /// Posições a partir daqui foram definidas na ordem manual. As menores vêm da
  /// ordem de criação. A diferença permite recuperar a ordem manual depois de
  /// usar outra, em qualquer aparelho.
  static const _manualOrderStart = 100000;

  /// Posição depois de todos os itens da lista aberta.
  int get _nextItemOrder =>
      _items.fold(-1, (max, i) => i.ordemDb > max ? i.ordemDb : max) + 1;

  /// Muda a ordem dos itens da lista aberta.
  ///
  /// A ordem manual começa com os itens como estão na tela, ou como o usuário os
  /// deixou da última vez que a usou.
  Future<void> setItemSort(ItemSort sort) async {
    final listId = _activeListId;
    final index = _shoppingLists.indexWhere((list) => list.id == listId);
    if (listId == null || index == -1 || itemSort == sort) return;

    final positions = <String, int>{};
    if (sort == ItemSort.manual &&
        !_items.any((item) => item.ordemDb >= _manualOrderStart)) {
      for (final categoryId in {for (final item in _items) item.categoryId}) {
        for (final item in getItemsByCategory(categoryId)) {
          positions[item.id] = _manualOrderStart + positions.length;
        }
      }
    }

    _shoppingLists[index] = _shoppingLists[index].copyWith(itemSort: sort);
    final sortOperation = syncOperation(PendingOperationType.updateList, {
      'listId': listId,
      'ordenacao': sort.code,
    });
    final saving = _repository.saveShoppingLists(
      _shoppingLists,
      _userIdentityService.currentOwnerId,
    );
    await _applyItemPositions(positions, [sortOperation]);
    await saving;
  }

  /// Leva um item não marcado para a posição [newIndex] entre os não marcados da
  /// categoria dele. Só vale na ordem manual.
  Future<void> reorderItem(String itemId, int newIndex) async {
    final item = _items.where((i) => i.id == itemId).firstOrNull;
    if (item == null || item.isChecked || itemSort != ItemSort.manual) return;

    final items = getItemsByCategory(
      item.categoryId,
    ).where((i) => !i.isChecked).toList();
    var orders = [for (final i in items) i.ordemDb];
    items.removeWhere((i) => i.id == itemId);
    items.insert(newIndex.clamp(0, items.length), item);

    // Reaproveita as posições da categoria, para alterar o mínimo de itens. Se
    // houver repetidas (dois aparelhos ao mesmo tempo), usa posições novas.
    if (orders.toSet().length != orders.length) {
      final next = _nextItemOrder;
      orders = [for (var i = 0; i < orders.length; i++) next + i];
    }
    await _applyItemPositions({
      for (final (index, i) in items.indexed)
        if (i.ordemDb != orders[index]) i.id: orders[index],
    });
  }

  Future<void> _applyItemPositions(
    Map<String, int> positions, [
    List<PendingOperation> operations = const [],
  ]) async {
    if (positions.isEmpty && operations.isEmpty) return;
    _items = [
      for (final item in _items) item.copyWith(ordemDb: positions[item.id]),
    ];
    notifyListeners();
    await _repository.saveItems(_activeListId!, _items);
    await _sync([
      ...operations,
      // Sem 'restaurar': mudar a posição não traz de volta um item excluído
      for (final MapEntry(key: id, value: order) in positions.entries)
        syncOperation(PendingOperationType.updateItem, {
          'itemId': id,
          'ordem': order,
        }),
    ]);
  }

  /// Finaliza uma lista e salva no histórico
  ///
  /// Retorna verdadeiro se o envio ficou esperando a conexão voltar.
  Future<bool> finalizeList(
    String listId, {
    required String location,
    required DateTime date,
    required double totalSpent,
  }) async {
    final index = _shoppingLists.indexWhere((list) => list.id == listId);
    // Uma compra já finalizada não pode ser alterada
    if (index == -1 || _shoppingLists[index].isCompleted) return false;

    final finalized = _shoppingLists[index].copyWith(
      isCompleted: true,
      purchaseLocation: location,
      purchaseDate: date,
      totalSpent: totalSpent,
      lastModifiedAt: DateTime.now(),
    );
    _shoppingLists[index] = finalized;

    await _repository.saveShoppingLists(
      _shoppingLists,
      _userIdentityService.currentOwnerId,
    );
    notifyListeners();

    return _sync([finalizeListOperation(finalized)]);
  }

  /// Envia compras finalizadas em versões anteriores que não chegaram ao
  /// histórico da nuvem. Executa uma única vez por conta.
  ///
  /// Retorna se a conferência já foi feita.
  Future<bool> _sendMissingHistory() async {
    final syncService = _syncService;
    if (!_isCloudEnabled || syncService == null) return false;
    final userId = _authenticatedUserId!;
    final doneKey = 'history_uploaded_$userId';
    if (_repository.prefs.getBool(doneKey) ?? false) return true;

    try {
      // As finalizadas nesta versão já estão na fila ou no histórico
      final finalized = completedLists;
      final queued = await syncService.queuedFinalizations();
      final candidates = [
        for (final list in finalized)
          if (list.ownerId == userId && !queued.contains(list.id)) list,
      ];

      if (candidates.isNotEmpty) {
        final sent = await _supabaseListService!.findFinalizedLists([
          for (final list in candidates) list.id,
        ]);
        final operations = [
          for (final list in candidates)
            if (!sent.contains(list.id)) ...[
              ...uploadListOperations(
                list: list,
                categories: await _repository.loadCategories(list.id),
                items: await _repository.loadItems(list.id),
                userId: userId,
              ),
              finalizeListOperation(list),
            ],
        ];
        if (userId != _authenticatedUserId) return false;
        await syncService.enqueueAll(operations);
      }
      await _repository.prefs.setBool(doneKey, true);
      return true;
    } catch (e) {
      // Sem conexão: tenta de novo na próxima abertura
      debugPrint('Erro ao conferir o histórico na nuvem: $e');
      return false;
    }
  }

  /// Exclui uma lista de compras e todos os seus dados
  ///
  /// Removes locally first (optimistic), then queues the change for Supabase
  /// when the user is authenticated. On error, the operation is enqueued for
  /// later sync.
  Future<void> deleteShoppingList(String listId) async {
    // --- Optimistic local delete ---
    _shoppingLists.removeWhere((list) => list.id == listId);

    // Remove os dados associados (categorias e itens)
    await _repository.deleteListData(listId);

    // Salva a lista atualizada de listas
    await _repository.saveShoppingLists(
      _shoppingLists,
      _userIdentityService.currentOwnerId,
    );

    // Se a lista excluída era a ativa, muda para outra
    if (_activeListId == listId) {
      _activeListId = _shoppingLists.isNotEmpty
          ? _shoppingLists.first.id
          : null;
      if (_activeListId != null) {
        await _loadListData(_activeListId!);
      } else {
        _categories = [];
        _items = [];
      }
    }

    notifyListeners();

    await _sync([
      syncOperation(PendingOperationType.deleteList, {'listId': listId}),
    ]);
  }

  /// Duplica uma lista de compras com todas as suas categorias e itens
  ///
  /// A cópia recebe IDs próprios, para que editá-la não altere a original.
  Future<void> duplicateShoppingList(String listId) async {
    final original = _shoppingLists.firstWhere((list) => list.id == listId);
    final now = DateTime.now();

    // Cria nova lista com nome modificado
    final newList = ShoppingList(
      id: _uuid.v4(),
      name: '${original.name} (cópia)',
      ownerId: _userIdentityService.currentOwnerId,
      createdAt: now,
      lastModifiedAt: now,
      itemSort: original.itemSort,
    );

    final content = remapListContent(
      (
        categories: await _repository.loadCategories(listId),
        items: await _repository.loadItems(listId),
      ),
      listId: newList.id,
      categoryId: (_) => _uuid.v4(),
      itemId: (_) => _uuid.v4(),
    );

    // Salva os dados da nova lista
    await _repository.saveCategories(newList.id, content.categories);
    await _repository.saveItems(newList.id, content.items);

    // Adiciona a nova lista à lista de listas
    _shoppingLists.add(newList);
    await _repository.saveShoppingLists(
      _shoppingLists,
      _userIdentityService.currentOwnerId,
    );

    notifyListeners();

    await _sync(
      uploadListOperations(
        list: newList,
        categories: content.categories,
        items: content.items,
        userId: _authenticatedUserId ?? '',
        origem: 'duplicada',
      ),
    );
  }

  /// Recupera dados de uma lista específica (para histórico) sem torná-la ativa
  Future<Map<String, dynamic>> getHistoryListData(String listId) async {
    final categories = await _repository.loadCategories(listId);
    final items = await _repository.loadItems(listId);
    return {'categories': categories, 'items': items};
  }

  // ==================== Categorias ====================

  /// Adiciona nova categoria
  ///
  /// Returns an [AddCategoryResult] containing the category ID and a flag indicating
  /// whether the operation was queued for offline sync (i.e., Supabase failed).
  Future<AddCategoryResult> addCategory(String name) async {
    if (_activeListId == null) {
      return const AddCategoryResult(id: '', wasQueuedForSync: false);
    }

    final listId = _activeListId!;
    final corHex = '#E3F2FD'; // Default color

    final newCategory = models.Category.create(
      id: _uuid.v4(),
      name: name,
      // Assign next sort order at the end of current categories
      sortOrder: (_categories.isEmpty
          ? 0
          : _categories
                    .map((c) => c.sortOrder)
                    .reduce((a, b) => a > b ? a : b) +
                1),
      corHex: corHex,
    );

    // --- Optimistic local add ---
    _categories.add(newCategory);
    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    notifyListeners();

    final wasQueued = await _sync([
      createCategoryOperation(newCategory, listId),
    ]);
    return AddCategoryResult(id: newCategory.id, wasQueuedForSync: wasQueued);
  }

  /// Remove categoria (itens ficam sem categoria)
  Future<void> removeCategory(String categoryId) async {
    if (_activeListId == null) return;
    if (categoryId == 'sem-categoria')
      return; // Keep protection for virtual category

    // --- Optimistic local remove ---
    _categories.removeWhere((cat) => cat.id == categoryId);

    // Move itens da categoria removida para uncategorized (null categoryId)
    _items = _items.map((item) {
      if (item.categoryId == categoryId) {
        return item.copyWith(
          categoryId: null,
        ); // Set to null, not 'sem-categoria'
      }
      return item;
    }).toList();

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    await _sync([
      syncOperation(PendingOperationType.deleteCategory, {
        'categoryId': categoryId,
      }),
    ]);
  }

  /// Exclui uma categoria e todos os seus itens
  Future<void> deleteCategory(String categoryId) async {
    if (_activeListId == null) return;
    if (categoryId == 'sem-categoria') return;

    // --- Optimistic local delete ---
    _categories.removeWhere((cat) => cat.id == categoryId);
    final removedItemIds = [
      for (final item in _items)
        if (item.categoryId == categoryId) item.id,
    ];
    _items.removeWhere((item) => item.categoryId == categoryId);

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    await _sync([
      for (final itemId in removedItemIds)
        syncOperation(PendingOperationType.deleteItem, {'itemId': itemId}),
      syncOperation(PendingOperationType.deleteCategory, {
        'categoryId': categoryId,
      }),
    ]);
  }

  /// Edita o nome de uma categoria existente
  Future<void> editCategory(String categoryId, String newName) async {
    if (_activeListId == null) return;

    // --- Optimistic local update ---
    _categories = _categories.map((cat) {
      if (cat.id == categoryId) {
        return cat.copyWith(name: newName);
      }
      return cat;
    }).toList();

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    notifyListeners();

    await _sync([
      syncOperation(PendingOperationType.updateCategory, {
        'categoryId': categoryId,
        'newName': newName,
      }),
    ]);
  }

  /// Edita a cor de uma categoria existente
  Future<void> editCategoryColor(String categoryId, int colorValue) async {
    if (_activeListId == null) return;

    // --- Optimistic local update ---
    _categories = _categories.map((cat) {
      if (cat.id == categoryId) {
        return cat.copyWith(colorValue: colorValue);
      }
      return cat;
    }).toList();

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    notifyListeners();

    // "Sem categoria" só existe no aparelho
    if (categoryId == semCategoriaId) return;
    await _sync([
      syncOperation(PendingOperationType.updateCategory, {
        'categoryId': categoryId,
        'newCorHex': colorToHex(colorValue),
      }),
    ]);
  }

  /// Alterna estado de colapso de uma categoria
  Future<void> toggleCategoryCollapse(String categoryId) async {
    if (_activeListId == null) return;

    // --- Optimistic local update ---
    final category = _categories.firstWhere((cat) => cat.id == categoryId);
    final newCollapsedState = !category.isCollapsed;

    _categories = _categories.map((cat) {
      if (cat.id == categoryId) {
        return cat.copyWith(isCollapsed: newCollapsedState);
      }
      return cat;
    }).toList();

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    notifyListeners();

    // "Sem categoria" só existe no aparelho
    if (categoryId == semCategoriaId) return;
    await _sync([
      syncOperation(PendingOperationType.updateCategory, {
        'categoryId': categoryId,
        'newColapsada': newCollapsedState,
      }),
    ]);
  }

  /// Reordena categorias mantendo "Sem categoria" fora da lista reordenavel
  Future<void> reorderCategories(int oldIndex, int newIndex) async {
    if (_activeListId == null) return;
    if (oldIndex == newIndex) return;
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }

    // Reorder only within the active (not-completed) group
    final reorderableCategories = _categories
        .where((cat) => cat.id != 'sem-categoria')
        .toList();

    // Disallow moving a category that is already completed
    final movedCategory = reorderableCategories[oldIndex];
    if (isCategoryCompleted(movedCategory.id)) return;

    // Build active and completed groups preserving relative order
    final activeCats = <models.Category>[];
    final completedCats = <models.Category>[];
    for (final c in reorderableCategories) {
      if (isCategoryCompleted(c.id)) {
        completedCats.add(c);
      } else {
        activeCats.add(c);
      }
    }

    // Compute positions within activeCats based on original indexes
    final activeOldIndex = activeCats.indexWhere(
      (c) => c.id == movedCategory.id,
    );
    if (activeOldIndex == -1) return; // safety

    // Convert newIndex (index in reorderableCategories) to index within activeCats
    var activeNewIndex = 0;
    for (var i = 0; i < newIndex; i++) {
      if (!isCategoryCompleted(reorderableCategories[i].id)) activeNewIndex++;
    }

    // Remove and insert within active list
    activeCats.removeAt(activeOldIndex);
    // Clamp insertion index
    if (activeNewIndex < 0) activeNewIndex = 0;
    if (activeNewIndex > activeCats.length) activeNewIndex = activeCats.length;
    activeCats.insert(activeNewIndex, movedCategory);

    // Rebuild full categories list with sem-categoria first
    final semCategoria = _categories.firstWhere(
      (cat) => cat.id == 'sem-categoria',
    );
    _categories = [semCategoria, ...activeCats, ...completedCats];

    // Update sortOrder to reflect new persisted order (preserve sem-categoria at 0)
    final reordered = _resequenceCategories();

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    notifyListeners();

    await _syncCategoryOrder(reordered);
  }

  // ==================== Itens ====================

  /// Adds a new item to a category (or to 'sem-categoria' when categoryId is null).
  ///
  Future<void> addItem(
    String name,
    String? categoryId, {
    double? quantityValue,
    String? quantityUnit,
    double? priceValue,
    String? priceUnit,
    double? totalValue,
    ItemOrigem origem = ItemOrigem.manual,
  }) async {
    if (_activeListId == null) return;

    final listId = _activeListId!;
    final newItem = ShoppingItem.create(
      id: _uuid.v4(),
      name: name,
      categoryId: normalizeCategoryId(categoryId),
      listId: _activeListId,
      quantityValue: quantityValue ?? 0.0,
      quantityUnit: quantityUnit ?? 'und',
      priceValue: priceValue ?? 0.0,
      priceUnit: priceUnit ?? 'und',
      totalValue: totalValue ?? 0.0,
      origem: origem,
      ordemDb: _nextItemOrder,
    );

    // --- Optimistic local add ---
    _items.add(newItem);
    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate category ordering because adding an item can change completion
    await reorderCategoriesBasedOnCompletion();

    await _sync([createItemOperation(newItem, listId)]);
  }

  /// Itens já usados nas listas e compras deste aparelho, para sugerir.
  Future<List<ItemSuggestion>> loadItemSuggestions() async =>
      buildItemSuggestions([
        for (final list in _shoppingLists)
          (
            categories: await _repository.loadCategories(list.id),
            items: await _repository.loadItems(list.id),
          ),
      ]);

  /// Removes an item from the list (soft-deletes in Supabase).
  ///
  /// Removes locally first (optimistic), then queues the soft-delete for Supabase.
  Future<void> removeItem(String itemId) async {
    if (_activeListId == null) return;

    _items.removeWhere((item) => item.id == itemId);
    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate categories since removing an item may change completion state
    await reorderCategoriesBasedOnCompletion();

    await _sync([
      syncOperation(PendingOperationType.deleteItem, {'itemId': itemId}),
    ]);
  }

  /// Edits an existing item with the provided fields.
  ///
  /// Updates locally first (optimistic), then queues the change for Supabase.
  /// If the item was LLM-generated, its [origem] is promoted to [ItemOrigem.ajuste].
  Future<void> editItem(
    String itemId, {
    String? name,
    double? quantityValue,
    String? quantityUnit,
    double? priceValue,
    String? priceUnit,
    double? totalValue,
  }) async {
    if (_activeListId == null) return;

    ShoppingItem? updatedItem;
    _items = _items.map((item) {
      if (item.id == itemId) {
        // Promote origem from llm → ajuste when the user edits an LLM item
        final newOrigem = item.origem == ItemOrigem.llm
            ? ItemOrigem.ajuste
            : item.origem;
        final updated = item.copyWith(
          name: name,
          quantityValue: quantityValue,
          quantityUnit: quantityUnit,
          priceValue: priceValue,
          priceUnit: priceUnit,
          totalValue: totalValue,
          origem: newOrigem,
          atualizadoEm: DateTime.now(),
        );
        updatedItem = updated;
        return updated;
      }
      return item;
    }).toList();

    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    await reorderCategoriesBasedOnCompletion();

    if (updatedItem == null) return;
    await _sync([
      syncOperation(PendingOperationType.updateItem, {
        'itemId': itemId,
        // Alterar um item excluído em outro aparelho o traz de volta
        'restaurar': true,
        'nome': ?name,
        'quantidadeCompra': ?quantityValue,
        'unidadeCompra': ?quantityUnit,
        if (priceValue != null) 'precoCentavos': toCents(priceValue),
        'unidadePreco': ?priceUnit,
        'fatorConversao': ShoppingItem.conversionFactor(
          updatedItem!.quantityUnit,
          updatedItem!.priceUnit,
        ),
        if (totalValue != null) 'totalCentavos': toCents(totalValue),
        'origem': updatedItem!.origem.name,
      }),
    ]);
  }

  /// Marks/unmarks an item as checked.
  ///
  /// When checked:
  /// - Sets checkedAt for ordering
  /// - Item is automatically moved to the end via sorting
  ///
  /// When unchecked:
  /// - Clears checkedAt
  /// - Item returns to the top (among unchecked items)
  Future<void> toggleItemCheck(String itemId) async {
    if (_activeListId == null) return;

    ShoppingItem? updatedItem;
    _items = _items.map((item) {
      if (item.id == itemId) {
        final newCheckedState = !item.isChecked;
        final updated = item.copyWith(
          isChecked: newCheckedState,
          checkedAt: newCheckedState ? DateTime.now() : null,
          atualizadoEm: DateTime.now(),
        );
        updatedItem = updated;
        return updated;
      }
      return item;
    }).toList();

    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate ordering - toggling can change category completion
    await reorderCategoriesBasedOnCompletion();

    if (updatedItem == null) return;
    await _sync([
      syncOperation(PendingOperationType.updateItem, {
        'itemId': itemId,
        // Alterar um item excluído em outro aparelho o traz de volta
        'restaurar': true,
        'completo': updatedItem!.isChecked,
        'completoEm': updatedItem!.checkedAt?.toUtc().toIso8601String(),
      }),
    ]);
  }

  /// Marks an item as checked (no-op if already checked).
  Future<void> markItemChecked(String itemId) async {
    if (_activeListId == null) return;

    ShoppingItem? updatedItem;
    var didUpdate = false;
    _items = _items.map((item) {
      if (item.id == itemId) {
        if (item.isChecked) return item;
        didUpdate = true;
        final updated = item.copyWith(
          isChecked: true,
          checkedAt: DateTime.now(),
          atualizadoEm: DateTime.now(),
        );
        updatedItem = updated;
        return updated;
      }
      return item;
    }).toList();

    if (!didUpdate) return;
    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate ordering after marking
    await reorderCategoriesBasedOnCompletion();

    await _sync([
      syncOperation(PendingOperationType.updateItem, {
        'itemId': itemId,
        // Alterar um item excluído em outro aparelho o traz de volta
        'restaurar': true,
        'completo': true,
        'completoEm': updatedItem!.checkedAt?.toUtc().toIso8601String(),
      }),
    ]);
  }

  /// Restores a removed item (used by Undo).
  ///
  /// Re-inserts locally and re-creates in Supabase (since the item was
  /// soft-deleted, we insert a fresh row with the same data).
  Future<void> restoreItem(ShoppingItem removedItem) async {
    if (_activeListId == null) return;

    final listId = _activeListId!;
    // No banco, o item removido continua existindo com `removido_em`, então a
    // restauração cria um registro novo.
    final item = removedItem.copyWith(
      id: _uuid.v4(),
      listId: listId,
      categoryId: normalizeCategoryId(removedItem.categoryId),
    );

    _items.removeWhere((existing) => existing.id == removedItem.id);
    _items.add(item);
    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Restoring an item can change completion state
    await reorderCategoriesBasedOnCompletion();

    await _sync([createItemOperation(item, listId)]);
  }

  /// Moves an existing item to another category (or to 'sem-categoria' when null).
  Future<void> moveItemToCategory(
    String itemId,
    String? destinationCategoryId,
  ) async {
    if (_activeListId == null) return;

    final newCategoryId = normalizeCategoryId(destinationCategoryId);

    final existingIndex = _items.indexWhere((i) => i.id == itemId);
    if (existingIndex == -1) return;

    final existing = _items[existingIndex];
    if (existing.categoryId == newCategoryId) return; // no-op

    // Na ordem manual, entra no fim da outra categoria
    final newOrder = itemSort == ItemSort.manual ? _nextItemOrder : null;

    _items = _items.map((item) {
      if (item.id == itemId) {
        return item.copyWith(
          categoryId: newCategoryId,
          ordemDb: newOrder,
          atualizadoEm: DateTime.now(),
        );
      }
      return item;
    }).toList();

    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate categories since source/destination completion may change
    await reorderCategoriesBasedOnCompletion();

    await _sync([
      syncOperation(PendingOperationType.updateItem, {
        'itemId': itemId,
        // Alterar um item excluído em outro aparelho o traz de volta
        'restaurar': true,
        'categoryId': newCategoryId,
        'ordem': ?newOrder,
      }),
    ]);
  }

  /// Copies an existing item into another category (creates a new item).
  ///
  /// The copied item will be unchecked by default and have a new id/createdAt.
  Future<void> copyItemToCategory(
    String itemId,
    String? destinationCategoryId,
  ) async {
    if (_activeListId == null) return;

    final originalIndex = _items.indexWhere((i) => i.id == itemId);
    if (originalIndex == -1) return;
    final original = _items[originalIndex];

    final listId = _activeListId!;

    final newItem = ShoppingItem.create(
      id: _uuid.v4(),
      name: original.name,
      quantityValue: original.quantityValue,
      quantityUnit: original.quantityUnit,
      priceValue: original.priceValue,
      priceUnit: original.priceUnit,
      totalValue: original.totalValue,
      categoryId: normalizeCategoryId(destinationCategoryId),
      listId: _activeListId,
      isChecked: false,
      origem: ItemOrigem.manual,
      ordemDb: _nextItemOrder,
    );

    // --- Optimistic local add ---
    _items.add(newItem);
    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate categories since destination completion may change
    await reorderCategoriesBasedOnCompletion();

    await _sync([createItemOperation(newItem, listId)]);
  }

  // ==================== Utilidades ====================

  /// Verifica se uma categoria está colapsada
  bool isCategoryCollapsed(String? categoryId) {
    final searchId = categoryId ?? 'sem-categoria';
    final category = _categories.firstWhere(
      (cat) => cat.id == searchId,
      orElse: () => models.Category(id: '', name: '', isCollapsed: false),
    );
    return category.isCollapsed;
  }

  /// Retorna true se a categoria for considerada COMPLETA:
  /// - Não é a categoria especial 'sem-categoria'
  /// - Possui ao menos 1 item
  /// - Todos os seus itens possuem isChecked == true
  bool isCategoryCompleted(String? categoryId) {
    if (categoryId == null) return false;
    if (categoryId == 'sem-categoria') return false;

    final categoryItems = _items
        .where((i) => i.categoryId == categoryId)
        .toList();
    if (categoryItems.isEmpty) {
      return false; // Empty categories are NOT completed
    }

    return categoryItems.every((i) => i.isChecked);
  }

  /// Reorders categories so that completed categories move to the end
  /// - Preserves manual order among active (not completed) categories
  /// - Preserves relative order among completed categories (stable)
  /// - Does nothing during initial loading
  Future<void> reorderCategoriesBasedOnCompletion() async {
    if (_isLoading) return; // do not reorder while loading
    if (_activeListId == null) return;

    final sem = _categories.firstWhere(
      (c) => c.id == 'sem-categoria',
      orElse: () => models.Category(id: 'sem-categoria', name: 'Sem categoria'),
    );

    // Only consider reorderable categories (exclude sem-categoria)
    final others = _categories.where((c) => c.id != 'sem-categoria').toList();

    final active = <models.Category>[];
    final completed = <models.Category>[];
    for (final c in others) {
      if (isCategoryCompleted(c.id)) {
        completed.add(c);
      } else {
        active.add(c);
      }
    }

    final newOrder = [sem, ...active, ...completed];

    // Check if order changed (compare ids)
    final same =
        newOrder.length == _categories.length &&
        Iterable.generate(
          newOrder.length,
        ).every((i) => newOrder[i].id == _categories[i].id);

    if (same) return;

    _categories = newOrder;

    // Update sortOrder values to persist the order (sem-categoria at 0)
    final reordered = _resequenceCategories();

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    notifyListeners();

    await _syncCategoryOrder(reordered);
  }

  /// Numera as categorias pela posição atual e retorna as que mudaram.
  List<models.Category> _resequenceCategories() {
    final changed = <models.Category>[];
    for (var i = 0; i < _categories.length; i++) {
      if (_categories[i].sortOrder == i) continue;
      _categories[i] = _categories[i].copyWith(sortOrder: i);
      changed.add(_categories[i]);
    }
    return changed;
  }

  Future<void> _syncCategoryOrder(List<models.Category> changed) => _sync([
    for (final category in changed)
      if (category.id != semCategoriaId)
        syncOperation(PendingOperationType.updateCategory, {
          'categoryId': category.id,
          'newOrdem': category.sortOrder,
        }),
  ]);

  /// Limpa todos os dados (para testes)
  Future<void> clearAll() async {
    _shoppingLists = [];
    _categories = [];
    _items = [];
    _activeListId = null;
    await _repository.clearAll();
    notifyListeners();
  }

  /// Updates the lastModifiedAt timestamp for the current active list
  Future<void> _updateActiveListTimestamp() async {
    if (_activeListId == null) return;
    final index = _shoppingLists.indexWhere((list) => list.id == _activeListId);
    if (index == -1) return;

    _shoppingLists[index] = _shoppingLists[index].copyWith(
      lastModifiedAt: DateTime.now(),
    );
    await _repository.saveShoppingLists(
      _shoppingLists,
      _userIdentityService.currentOwnerId,
    );
  }
}
