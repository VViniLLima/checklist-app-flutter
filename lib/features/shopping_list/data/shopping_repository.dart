import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../models/category.dart';
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';
import 'list_content_copy.dart';

/// Repositório responsável por persistir e recuperar dados da lista de compras
///
/// Utiliza shared_preferences para armazenamento local simples
/// Serializa categorias, itens e listas como JSON
class ShoppingRepository {
  static const String _categoriesKey = 'shopping_categories';
  static const String _itemsKey = 'shopping_items';
  static const String _listsKey = 'shopping_lists';
  static const String _activeListKey = 'active_shopping_list_id';

  final SharedPreferences _prefs;

  SharedPreferences get prefs => _prefs;

  ShoppingRepository(this._prefs);

  /// Factory para criar instância do repositório de forma assíncrona
  static Future<ShoppingRepository> create() async {
    final prefs = await SharedPreferences.getInstance();
    return ShoppingRepository(prefs);
  }

  // ==================== Shopping Lists ====================

  /// Salva lista de listas de compras para um owner específico
  ///
  /// Carrega todas as listas, substitui as do owner especificado, e salva tudo de volta.
  /// Isso preserva os dados de outros owners.
  Future<void> saveShoppingLists(
    List<ShoppingList> lists,
    String ownerId,
  ) async {
    // Leitura síncrona: um `await` entre ler e gravar permitiria sobrescrever
    // uma alteração simultânea
    final allLists = _readAllShoppingLists();

    // Remove as listas do owner atual
    allLists.removeWhere((list) => list.ownerId == ownerId);

    // Adiciona as novas listas do owner
    allLists.addAll(lists);

    // Salva tudo de volta
    final jsonList = allLists.map((l) => l.toJson()).toList();
    final jsonString = jsonEncode(jsonList);
    await _prefs.setString(_listsKey, jsonString);
  }

  /// Substitui as listas de todos os owners (usado apenas para migração)
  Future<void> replaceAllShoppingLists(List<ShoppingList> lists) async {
    await _prefs.setString(
      _listsKey,
      jsonEncode(lists.map((l) => l.toJson()).toList()),
    );
  }

  /// Substitui todas as listas de um owner e o conteúdo delas.
  ///
  /// As gravações começam todas antes do primeiro `await`: quem ler ou gravar
  /// em seguida já encontra os dados novos.
  Future<void> replaceOwnerData(
    String ownerId,
    List<ShoppingList> lists,
    Map<String, ListContent> contents,
  ) {
    final all = _readAllShoppingLists();
    final newIds = {for (final list in lists) list.id};
    final removedIds = [
      for (final list in all)
        if (list.ownerId == ownerId && !newIds.contains(list.id)) list.id,
    ];
    return Future.wait([
      for (final MapEntry(key: listId, value: content) in contents.entries) ...[
        saveCategories(listId, content.categories),
        saveItems(listId, content.items),
      ],
      replaceAllShoppingLists([
        for (final list in all)
          if (list.ownerId != ownerId) list,
        ...lists,
      ]),
      for (final id in removedIds) ...[
        _prefs.remove('${_categoriesKey}_$id'),
        _prefs.remove('${_itemsKey}_$id'),
      ],
    ]);
  }

  /// Passa as listas [listIds] de um dono para outro. O conteúdo é guardado
  /// pelo ID da lista e não precisa mudar.
  ///
  /// Se [toOwner] já tiver a lista, só retira a repetida de [fromOwner].
  Future<void> moveLists(
    Set<String> listIds,
    String fromOwner,
    String toOwner,
  ) {
    final all = _readAllShoppingLists();
    final existing = {
      for (final list in all)
        if (list.ownerId == toOwner) list.id,
    };
    return replaceAllShoppingLists([
      for (final list in all)
        if (list.ownerId != fromOwner || !listIds.contains(list.id))
          list
        else if (!existing.contains(list.id))
          list.copyWith(ownerId: toOwner),
    ]);
  }

  /// Guarda uma cópia dos dados do aparelho, se ainda não houver uma em [key].
  Future<void> backup(String key) async {
    if (_prefs.containsKey(key)) return;
    await _prefs.setString(
      key,
      jsonEncode({
        for (final k in _prefs.getKeys())
          if (k.startsWith('shopping_')) k: _prefs.get(k),
      }),
    );
  }

  /// Carrega lista de listas de compras filtrada por owner
  Future<List<ShoppingList>> loadShoppingLists(String ownerId) async {
    final allLists = await loadAllShoppingListsRaw();
    return allLists.where((list) => list.ownerId == ownerId).toList();
  }

  /// Carrega todas as listas sem filtro.
  ///
  /// Versões anteriores salvavam a lista padrão repetida, com o mesmo ID e o
  /// mesmo conteúdo. Mantém só a primeira de cada dono, que é a que recebia as
  /// alterações do usuário.
  Future<List<ShoppingList>> loadAllShoppingListsRaw() async =>
      _readAllShoppingLists();

  List<ShoppingList> _readAllShoppingLists() {
    final jsonString = _prefs.getString(_listsKey);
    if (jsonString == null || jsonString.isEmpty) {
      return [];
    }

    try {
      final List<dynamic> jsonList = jsonDecode(jsonString);
      final seen = <(String, String)>{};
      return jsonList
          .map((json) => ShoppingList.fromJson(json as Map<String, dynamic>))
          .where((list) => seen.add((list.ownerId, list.id)))
          .toList();
    } catch (e) {
      return [];
    }
  }

  /// Migra listas sem owner para o owner especificado
  ///
  /// Retorna o número de listas migradas.
  Future<int> migrateOwnerlessLists(String ownerId) async {
    final allLists = await loadAllShoppingListsRaw();
    final ownerlessLists = allLists
        .where((list) => list.ownerId.isEmpty)
        .toList();

    if (ownerlessLists.isEmpty) {
      return 0;
    }

    // Atualiza as listas sem owner
    final updatedLists = allLists.map((list) {
      if (list.ownerId.isEmpty) {
        return list.copyWith(ownerId: ownerId);
      }
      return list;
    }).toList();

    // Salva tudo de volta
    final jsonList = updatedLists.map((l) => l.toJson()).toList();
    final jsonString = jsonEncode(jsonList);
    await _prefs.setString(_listsKey, jsonString);

    return ownerlessLists.length;
  }

  /// Salva o ID da lista ativa
  Future<void> saveActiveListId(String listId) async {
    await _prefs.setString(_activeListKey, listId);
  }

  /// Carrega o ID da lista ativa
  String? loadActiveListId() {
    return _prefs.getString(_activeListKey);
  }

  // ==================== Categories ====================

  /// Salva lista de categorias para uma lista específica
  Future<void> saveCategories(String listId, List<Category> categories) async {
    final key = '${_categoriesKey}_$listId';
    final jsonList = categories.map((c) => c.toJson()).toList();
    final jsonString = jsonEncode(jsonList);
    await _prefs.setString(key, jsonString);
  }

  /// Carrega lista de categorias de uma lista específica
  Future<List<Category>> loadCategories(String listId) async {
    final key = '${_categoriesKey}_$listId';
    final jsonString = _prefs.getString(key);
    if (jsonString == null || jsonString.isEmpty) {
      return [];
    }

    try {
      final List<dynamic> jsonList = jsonDecode(jsonString);
      return jsonList
          .map((json) => Category.fromJson(json as Map<String, dynamic>))
          .toList();
    } catch (e) {
      return [];
    }
  }

  // ==================== Items ====================

  /// Salva lista de itens para uma lista específica
  Future<void> saveItems(String listId, List<ShoppingItem> items) async {
    final key = '${_itemsKey}_$listId';
    final jsonList = items.map((item) => item.toJson()).toList();
    final jsonString = jsonEncode(jsonList);
    await _prefs.setString(key, jsonString);
  }

  /// Carrega lista de itens de uma lista específica
  Future<List<ShoppingItem>> loadItems(String listId) async {
    final key = '${_itemsKey}_$listId';
    final jsonString = _prefs.getString(key);
    if (jsonString == null || jsonString.isEmpty) {
      return [];
    }

    try {
      final List<dynamic> jsonList = jsonDecode(jsonString);
      return jsonList
          .map((json) => ShoppingItem.fromJson(json as Map<String, dynamic>))
          .toList();
    } catch (e) {
      return [];
    }
  }

  // ==================== Migration ====================

  /// Migra dados antigos para o novo formato com múltiplas listas
  Future<bool> needsMigration() async {
    final hasOldCategories = _prefs.containsKey(_categoriesKey);
    final hasOldItems = _prefs.containsKey(_itemsKey);
    final hasNewLists = _prefs.containsKey(_listsKey);

    return (hasOldCategories || hasOldItems) && !hasNewLists;
  }

  /// Executa a migração dos dados antigos
  Future<ShoppingList?> migrateOldData(String ownerId) async {
    // Carrega dados antigos
    final oldCategoriesJson = _prefs.getString(_categoriesKey);
    final oldItemsJson = _prefs.getString(_itemsKey);

    if (oldCategoriesJson == null && oldItemsJson == null) {
      return null;
    }

    // Cria a primeira lista
    final firstList = ShoppingList(
      id: const Uuid().v4(),
      name: 'Lista de compras 1',
      ownerId: ownerId,
      createdAt: DateTime.now(),
      lastModifiedAt: DateTime.now(),
    );

    // Salva a lista
    await saveShoppingLists([firstList], ownerId);
    await saveActiveListId(firstList.id);

    // Migra categorias
    if (oldCategoriesJson != null && oldCategoriesJson.isNotEmpty) {
      try {
        final List<dynamic> jsonList = jsonDecode(oldCategoriesJson);
        final categories = jsonList
            .map((json) => Category.fromJson(json as Map<String, dynamic>))
            .toList();
        await saveCategories(firstList.id, categories);
      } catch (e) {
        // Ignora erros de migração
      }
    }

    // Migra itens
    if (oldItemsJson != null && oldItemsJson.isNotEmpty) {
      try {
        final List<dynamic> jsonList = jsonDecode(oldItemsJson);
        final items = jsonList
            .map((json) => ShoppingItem.fromJson(json as Map<String, dynamic>))
            .toList();
        await saveItems(firstList.id, items);
      } catch (e) {
        // Ignora erros de migração
      }
    }

    // Remove dados antigos
    await _prefs.remove(_categoriesKey);
    await _prefs.remove(_itemsKey);

    return firstList;
  }

  // ==================== Limpeza ====================

  /// Limpa todos os dados salvos (útil para testes ou reset)
  Future<void> clearAll() async {
    final keys = _prefs.getKeys();
    for (final key in keys) {
      if (key.startsWith('shopping_')) {
        await _prefs.remove(key);
      }
    }
  }

  /// Remove todos os dados associados a uma lista específica
  Future<void> deleteListData(String listId) async {
    await _prefs.remove('${_categoriesKey}_$listId');
    await _prefs.remove('${_itemsKey}_$listId');
  }
}
