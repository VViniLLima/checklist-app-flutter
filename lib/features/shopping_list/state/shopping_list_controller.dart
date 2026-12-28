import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../models/category.dart' as models;
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';
import '../models/pending_operation.dart';
import '../data/list_content_copy.dart';
import '../data/shopping_repository.dart';
import '../../../core/services/user_identity_service.dart';
import '../../../core/services/sync_service.dart';
import '../services/supabase_list_service.dart';
import '../services/sync_operations.dart';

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
    service?.setCurrentUser(_authenticatedUserId);
  }

  /// Se as alterações devem ser enviadas ao Supabase (há usuário autenticado).
  bool get _isCloudEnabled =>
      _supabaseListService != null &&
      _authenticatedUserId != null &&
      _authenticatedUserId!.isNotEmpty;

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
  /// - Itens NÃO marcados primeiro (ordenados por createdAt)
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

  /// Aplica regras de ordenação:
  /// 1. Itens não marcados primeiro (ordem de criação)
  /// 2. Itens marcados no fim (ordem em que foram marcados)
  List<ShoppingItem> _sortItems(List<ShoppingItem> items) {
    final unchecked = items.where((item) => !item.isChecked).toList();
    final checked = items.where((item) => item.isChecked).toList();

    // Ordena não marcados por data de criação
    unchecked.sort((a, b) => a.createdAt.compareTo(b.createdAt));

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
          name: 'Lista de compras 1',
          ownerId: ownerId,
          createdAt: DateTime.now(),
          lastModifiedAt: DateTime.now(),
        );
        _shoppingLists = [defaultList];
        _activeListId = defaultList.id;
        await _repository.saveShoppingLists(_shoppingLists, ownerId);
      }

      await _loadActiveListForOwner();
    } catch (e) {
      debugPrint('Erro ao carregar dados: $e');
      _shoppingLists = [];
      _categories = [];
      _items = [];
    }

    _isLoading = false;
    notifyListeners();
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
  }

  /// Carrega dados de uma lista específica
  Future<void> _loadListData(String listId) async {
    _categories = await _repository.loadCategories(listId);
    _items = await _repository.loadItems(listId);

    // Ensure "Sem categoria" exists and then normalize sortOrder values
    _ensureSemCategoriaExists();
    await _normalizeCategorySortOrdersIfNeeded();

    // Ensure database has sem-categoria category for consistency
    await _initializeDatabaseCategories();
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
  /// Inserts locally first (optimistic), then attempts to persist to Supabase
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

    // --- Supabase persist (authenticated users only) ---
    if (_isCloudEnabled) {
      final userId = _authenticatedUserId!;
      try {
        await _supabaseListService!.insertList(
          id: newList.id,
          userId: userId,
          name: name,
        );
      } catch (e) {
        debugPrint('Erro ao salvar lista no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          await _syncService!.enqueue(
            createListOperation(newList, userId: userId),
          );
          return AddListResult(id: newList.id, wasQueuedForSync: true);
        }
      }
    }

    return AddListResult(id: newList.id, wasQueuedForSync: false);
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
  /// Updates locally first (optimistic), then attempts to persist to Supabase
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

    // Supabase sync (authenticated users only)
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.updateListName(listId, newName);
      } catch (e) {
        debugPrint('Erro ao renomear lista no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.renameList,
            payload: {'listId': listId, 'newName': newName},
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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
  }

  /// Finaliza uma lista e salva no histórico
  ///
  /// Returns true if the operation succeeded, false if it failed.
  /// For authenticated users, this will attempt to persist to Supabase.
  /// If Supabase fails, the local state is still updated but the method returns false.
  Future<bool> finalizeList(
    String listId, {
    required String location,
    required DateTime date,
    required double totalSpent,
  }) async {
    final index = _shoppingLists.indexWhere((list) => list.id == listId);
    if (index == -1) return false;

    // --- Optimistic local update ---
    _shoppingLists[index] = _shoppingLists[index].copyWith(
      isCompleted: true,
      purchaseLocation: location,
      purchaseDate: date,
      totalSpent: totalSpent,
      lastModifiedAt: DateTime.now(),
    );

    await _repository.saveShoppingLists(
      _shoppingLists,
      _userIdentityService.currentOwnerId,
    );
    notifyListeners();

    // --- Supabase persist (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        // Convert totalSpent from double to cents
        final valorTotalCentavos = (totalSpent * 100).round();

        await _supabaseListService!.finalizeList(
          listId: listId,
          ownerUsuarioId: _authenticatedUserId!,
          finalizadoPorUsuarioId: _authenticatedUserId!,
          localCompra: location,
          dataCompra: date,
          valorTotalCentavos: valorTotalCentavos,
        );
        return true;
      } catch (e) {
        debugPrint('Erro ao finalizar lista no Supabase: $e');
        // Return false to indicate Supabase sync failed
        // Note: We don't enqueue for sync because finalization is a one-time operation
        // that should be atomic. If it fails, the user should retry manually.
        return false;
      }
    }

    return true;
  }

  /// Exclui uma lista de compras e todos os seus dados
  ///
  /// Removes locally first (optimistic), then attempts to persist to Supabase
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

    // --- Supabase persist (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.deleteList(listId);
      } catch (e) {
        debugPrint('Erro ao excluir lista no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.deleteList,
            payload: {'listId': listId},
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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

    if (_isCloudEnabled) {
      await _syncService?.enqueueAll(
        uploadListOperations(
          list: newList,
          categories: content.categories,
          items: content.items,
          userId: _authenticatedUserId!,
          origem: 'duplicada',
        ),
      );
    }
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

    // --- Supabase persist (authenticated users only) ---
    if (_isCloudEnabled) {
      try {
        await _supabaseListService!.insertCategory(
          id: newCategory.id,
          listId: listId,
          name: name,
          corHex: corHex,
          ordem: newCategory.sortOrder,
        );
      } catch (e) {
        debugPrint('Erro ao salvar categoria no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          await _syncService!.enqueue(
            createCategoryOperation(newCategory, listId),
          );
          return AddCategoryResult(id: newCategory.id, wasQueuedForSync: true);
        }
      }
    }

    return AddCategoryResult(id: newCategory.id, wasQueuedForSync: false);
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

    // --- Supabase persist (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.deleteCategory(categoryId);
      } catch (e) {
        debugPrint('Erro ao remover categoria no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.deleteCategory,
            payload: {'categoryId': categoryId},
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
  }

  /// Exclui uma categoria e todos os seus itens
  Future<void> deleteCategory(String categoryId) async {
    if (_activeListId == null) return;
    if (categoryId == 'sem-categoria') return;

    // --- Optimistic local delete ---
    _categories.removeWhere((cat) => cat.id == categoryId);
    _items.removeWhere((item) => item.categoryId == categoryId);

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // --- Supabase persist (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.deleteCategory(categoryId);
      } catch (e) {
        debugPrint('Erro ao excluir categoria no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.deleteCategory,
            payload: {'categoryId': categoryId},
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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

    // --- Supabase persist (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.updateCategoryName(categoryId, newName);
      } catch (e) {
        debugPrint('Erro ao atualizar categoria no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.updateCategory,
            payload: {'categoryId': categoryId, 'newName': newName},
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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

    // --- Supabase persist (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        // Convert int colorValue to hex string
        final corHex =
            '#${colorValue.toRadixString(16).padLeft(8, '0').toUpperCase()}';
        await _supabaseListService!.updateCategoryColor(categoryId, corHex);
      } catch (e) {
        debugPrint('Erro ao atualizar cor da categoria no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          final corHex =
              '#${colorValue.toRadixString(16).padLeft(8, '0').toUpperCase()}';
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.updateCategory,
            payload: {'categoryId': categoryId, 'newCorHex': corHex},
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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

    // --- Supabase sync (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.updateCategoryCollapsed(
          categoryId,
          newCollapsedState,
        );
      } catch (e) {
        debugPrint('Erro ao atualizar colapso da categoria no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.updateCategory,
            payload: {
              'categoryId': categoryId,
              'newColapsada': newCollapsedState,
            },
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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
    for (var i = 0; i < _categories.length; i++) {
      _categories[i] = _categories[i].copyWith(sortOrder: i);
    }

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    notifyListeners();

    // --- Supabase sync (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        // Sync ordem for all categories (except sem-categoria which is local-only)
        for (final cat in _categories) {
          if (cat.id != 'sem-categoria') {
            await _supabaseListService!.updateCategoryOrder(
              cat.id,
              cat.sortOrder,
            );
          }
        }
      } catch (e) {
        debugPrint('Erro ao atualizar ordem das categorias no Supabase: $e');
        // Enqueue for sync instead of rethrowing
        if (_syncService != null) {
          // Queue updateCategory operations for each category with new ordem
          for (final cat in _categories) {
            if (cat.id != 'sem-categoria') {
              final operation = PendingOperation(
                id: newOperationId(),
                type: PendingOperationType.updateCategory,
                payload: {'categoryId': cat.id, 'newOrdem': cat.sortOrder},
                timestamp: DateTime.now(),
              );
              await _syncService!.enqueue(operation);
            }
          }
        }
      }
    }
  }

  // ==================== Itens ====================

  /// Converts a double currency value to integer cents (e.g. 2.50 → 250).
  static int _toCents(double value) => (value * 100).round();

  /// Cria [item] no Supabase, ou o coloca na fila se o envio falhar.
  Future<void> _sendNewItem(ShoppingItem item, String listId) async {
    if (!_isCloudEnabled) return;
    try {
      await _supabaseListService!.insertItem(
        id: item.id,
        listId: listId,
        categoryId: item.categoryId,
        nome: item.name,
        quantidadeCompra: item.quantityValue > 0 ? item.quantityValue : 1,
        unidadeCompra: item.quantityUnit,
        precoCentavos: _toCents(item.priceValue),
        unidadePreco: item.priceUnit,
        totalCentavos: _toCents(item.totalValue),
        completo: item.isChecked,
        completoEm: item.checkedAt,
        origem: item.origem.name,
        ordem: item.ordemDb,
      );
    } catch (e) {
      debugPrint('Erro ao salvar item no Supabase: $e');
      await _syncService?.enqueue(createItemOperation(item, listId));
    }
  }

  /// Adds a new item to a category (or to 'sem-categoria' when categoryId is null).
  ///
  /// Inserts locally first (optimistic), then attempts to persist to Supabase.
  /// On failure, the operation is enqueued for later sync.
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
      ordemDb: _items.length,
    );

    // --- Optimistic local add ---
    _items.add(newItem);
    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate category ordering because adding an item can change completion
    await reorderCategoriesBasedOnCompletion();

    await _sendNewItem(newItem, listId);
  }

  /// Removes an item from the list (soft-deletes in Supabase).
  ///
  /// Removes locally first (optimistic), then attempts to soft-delete in Supabase.
  /// On failure, the operation is enqueued for later sync.
  Future<void> removeItem(String itemId) async {
    if (_activeListId == null) return;

    _items.removeWhere((item) => item.id == itemId);
    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate categories since removing an item may change completion state
    await reorderCategoriesBasedOnCompletion();

    // --- Supabase persist (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.softDeleteItem(itemId);
      } catch (e) {
        debugPrint('Erro ao remover item no Supabase: $e');
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.deleteItem,
            payload: {'itemId': itemId},
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
  }

  /// Edits an existing item with the provided fields.
  ///
  /// Updates locally first (optimistic), then attempts to persist to Supabase.
  /// If the item was LLM-generated, its [origem] is promoted to [ItemOrigem.ajuste].
  /// On failure, the operation is enqueued for later sync.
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

    // --- Supabase persist (authenticated users only) ---
    if (updatedItem != null &&
        _supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.updateItem(
          itemId: itemId,
          nome: name,
          quantidadeCompra: quantityValue,
          unidadeCompra: quantityUnit,
          precoCentavos: priceValue != null ? _toCents(priceValue) : null,
          unidadePreco: priceUnit,
          totalCentavos: totalValue != null ? _toCents(totalValue) : null,
          origem: updatedItem!.origem.name,
        );
      } catch (e) {
        debugPrint('Erro ao editar item no Supabase: $e');
        if (_syncService != null) {
          final payload = <String, dynamic>{'itemId': itemId};
          if (name != null) payload['nome'] = name;
          if (quantityValue != null) {
            payload['quantidadeCompra'] = quantityValue;
          }
          if (quantityUnit != null) payload['unidadeCompra'] = quantityUnit;
          if (priceValue != null) {
            payload['precoCentavos'] = _toCents(priceValue);
          }
          if (priceUnit != null) payload['unidadePreco'] = priceUnit;
          if (totalValue != null) {
            payload['totalCentavos'] = _toCents(totalValue);
          }
          payload['origem'] = updatedItem!.origem.name;
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.updateItem,
            payload: payload,
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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

    // --- Supabase persist (authenticated users only) ---
    if (updatedItem != null &&
        _supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.updateItem(
          itemId: itemId,
          completo: updatedItem!.isChecked,
          completoEm: updatedItem!.checkedAt,
        );
      } catch (e) {
        debugPrint('Erro ao atualizar estado do item no Supabase: $e');
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.updateItem,
            payload: {
              'itemId': itemId,
              'completo': updatedItem!.isChecked,
              'completoEm': updatedItem!.checkedAt?.toUtc().toIso8601String(),
            },
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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

    // --- Supabase persist (authenticated users only) ---
    if (updatedItem != null &&
        _supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.updateItem(
          itemId: itemId,
          completo: true,
          completoEm: updatedItem!.checkedAt,
        );
      } catch (e) {
        debugPrint('Erro ao marcar item no Supabase: $e');
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.updateItem,
            payload: {
              'itemId': itemId,
              'completo': true,
              'completoEm': updatedItem!.checkedAt?.toUtc().toIso8601String(),
            },
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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

    await _sendNewItem(item, listId);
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

    _items = _items.map((item) {
      if (item.id == itemId) {
        return item.copyWith(
          categoryId: newCategoryId,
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

    // --- Supabase persist (authenticated users only) ---
    if (_supabaseListService != null &&
        _authenticatedUserId != null &&
        _authenticatedUserId!.isNotEmpty) {
      try {
        await _supabaseListService!.updateItem(
          itemId: itemId,
          categoryId: newCategoryId,
        );
      } catch (e) {
        debugPrint('Erro ao mover item no Supabase: $e');
        if (_syncService != null) {
          final operation = PendingOperation(
            id: newOperationId(),
            type: PendingOperationType.updateItem,
            payload: {'itemId': itemId, 'categoryId': newCategoryId},
            timestamp: DateTime.now(),
          );
          await _syncService!.enqueue(operation);
        }
      }
    }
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
      ordemDb: _items.length,
    );

    // --- Optimistic local add ---
    _items.add(newItem);
    await _updateActiveListTimestamp();
    await _repository.saveItems(_activeListId!, _items);
    notifyListeners();

    // Re-evaluate categories since destination completion may change
    await reorderCategoriesBasedOnCompletion();

    await _sendNewItem(newItem, listId);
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
    for (var i = 0; i < _categories.length; i++) {
      _categories[i] = _categories[i].copyWith(sortOrder: i);
    }

    await _updateActiveListTimestamp();
    await _repository.saveCategories(_activeListId!, _categories);
    notifyListeners();
  }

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

  /// Ensures that the database has a sem-categoria category for the active list.
  /// This is useful for consistency and proper foreign key relationships.
  /// The database's get_or_create_sem_categoria function will handle the actual creation.
  Future<void> _ensureDatabaseSemCategoria() async {
    if (_activeListId == null) return;
    if (_supabaseListService == null) return;
    if (_authenticatedUserId == null || _authenticatedUserId!.isEmpty) return;

    try {
      // The database trigger will automatically create the category
      // when needed, but we can ensure it exists proactively.
      // This helps with initial data consistency.

      // We trigger the creation by calling a function that ensures the category exists
      // Since we don't have direct SQL access, we rely on the database's automatic handling
      debugPrint(
        'Database sem-categoria will be auto-created on first item insertion for list $_activeListId',
      );
    } catch (e) {
      debugPrint('Error ensuring database sem-categoria: $e');
      // Don't throw - this is best-effort initialization
    }
  }

  /// Called when initializing a list to ensure database consistency.
  Future<void> _initializeDatabaseCategories() async {
    await _ensureDatabaseSemCategoria();
  }
}
