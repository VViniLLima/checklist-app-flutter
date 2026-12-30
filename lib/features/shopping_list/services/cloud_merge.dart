import 'package:flutter/foundation.dart' show mapEquals;

import '../data/cloud_account.dart';
import '../data/list_content_copy.dart';
import '../models/category.dart';
import '../models/item_sort.dart';
import '../models/pending_operation.dart';
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';

/// Resultado de [mergePendingOperations].
class MergedAccount {
  final List<ShoppingList> lists;
  final Map<String, ListContent> contents;

  /// Operações que não têm mais efeito e devem sair da fila.
  final Set<String> obsoleteIds;

  /// Entre as [obsoleteIds], as que se perderam porque a lista foi excluída ou
  /// finalizada em outro aparelho. O valor é a lista.
  final Map<String, LostListChange> lost;

  /// Operações que o banco recusaria, já ajustadas, pelo ID.
  final Map<String, PendingOperation> corrected;

  const MergedAccount(
    this.lists,
    this.contents,
    this.obsoleteIds,
    this.corrected,
    this.lost,
  );
}

/// Lista em que uma alteração se perdeu.
typedef LostListChange = ({String id, String name, bool wasFinalized});

/// Aplica as alterações ainda não enviadas sobre o que está na nuvem.
///
/// O resultado é o estado que a nuvem terá depois do envio. Por isso, alterações
/// de outro aparelho aparecem sem esconder as deste, mesmo no mesmo item.
///
/// Conflitos em que a alteração pendente não pode mais ser enviada:
/// - lista excluída ou finalizada em outro aparelho: a alteração é descartada;
/// - categoria excluída em outro aparelho: o item fica sem categoria;
/// - categoria com o mesmo nome criada nos dois: vira uma só.
MergedAccount mergePendingOperations({
  required CloudAccount cloud,
  required List<PendingOperation> pending,
  required List<ShoppingList> localLists,
  required Map<String, ListContent> localContents,
}) => _Merge(cloud, localLists, localContents).run(pending);

class _Merge {
  final Map<String, ShoppingList> lists;
  final Map<String, Map<String, Category>> categories;
  final Map<String, Map<String, ShoppingItem>> items;

  final Map<String, ShoppingList> localLists;
  final Map<String, Category> localCategories;
  final Map<String, ShoppingItem> localItems;

  /// Lista de cada item e categoria. Operações antigas não informam a lista.
  final Map<String, String> listOf;

  /// Categorias deste aparelho substituídas por outra de mesmo nome.
  final aliases = <String, String>{};

  final obsoleteIds = <String>{};
  final corrected = <String, PendingOperation>{};
  final lost = <String, LostListChange>{};

  _Merge(
    CloudAccount cloud,
    List<ShoppingList> local,
    Map<String, ListContent> contents,
  ) : lists = {for (final list in cloud.lists) list.id: list},
      categories = {
        for (final MapEntry(:key, :value) in cloud.contents.entries)
          key: {for (final c in value.categories) c.id: c},
      },
      items = {
        for (final MapEntry(:key, :value) in cloud.contents.entries)
          key: {for (final i in value.items) i.id: i},
      },
      localLists = {for (final list in local) list.id: list},
      localCategories = {
        for (final content in contents.values)
          for (final c in content.categories)
            if (c.id != semCategoriaId) c.id: c,
      },
      localItems = {
        for (final content in contents.values)
          for (final i in content.items) i.id: i,
      },
      listOf = {
        for (final source in [contents, cloud.contents])
          for (final MapEntry(:key, :value) in source.entries) ...{
            for (final c in value.categories) c.id: key,
            for (final i in value.items) i.id: key,
          },
      };

  MergedAccount run(List<PendingOperation> pending) {
    pending.forEach(_apply);
    return MergedAccount(
      lists.values.toList(),
      {
        for (final id in lists.keys)
          id: (
            categories: categories[id]!.values.toList()
              ..sort((a, b) {
                final byOrder = a.sortOrder.compareTo(b.sortOrder);
                return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
              }),
            items: items[id]!.values.toList()
              ..sort((a, b) => a.createdAt.compareTo(b.createdAt)),
          ),
      },
      obsoleteIds,
      corrected,
      lost,
    );
  }

  void _apply(PendingOperation original) {
    final type = original.type;
    if (type == PendingOperationType.createList) {
      final local = localLists[original.targetId];
      if (local != null && !lists.containsKey(local.id)) {
        // A finalização, se houver, é outra operação
        lists[local.id] = _reopened(local);
        categories[local.id] = {};
        items[local.id] = {};
      }
      return;
    }

    final listId =
        original.payload['listId'] as String? ?? listOf[original.targetId];
    if (type == PendingOperationType.deleteList) {
      lists.remove(listId);
      return;
    }
    // Sem lista conhecida, não há o que mostrar nem como saber se é obsoleta
    if (listId == null) return;
    final list = lists[listId];
    if (list == null || list.isCompleted) {
      obsoleteIds.add(original.id);
      final local = localLists[listId];
      // Excluir algo que já não existe não é uma perda
      if (local != null && !original.isDelete) {
        lost[original.id] = (
          id: listId,
          name: local.name,
          wasFinalized: list != null,
        );
      }
      return;
    }

    final op = _correct(original, listId);
    switch (type) {
      case PendingOperationType.renameList:
        lists[listId] = list.copyWith(name: op.payload['newName'] as String);
      case PendingOperationType.updateList:
        lists[listId] = list.copyWith(
          isFavorite: op.payload['favorita'] as bool?,
          itemSort: op.payload.containsKey('ordenacao')
              ? ItemSort.fromCode(op.payload['ordenacao'])
              : null,
        );
      case PendingOperationType.finalizeList:
        lists[listId] = list.copyWith(
          isCompleted: true,
          purchaseLocation: op.payload['local'] as String,
          purchaseDate: DateTime.parse(op.payload['data'] as String),
          totalSpent: (op.payload['valorTotalCentavos'] as int) / 100,
        );
      case PendingOperationType.createCategory:
        _createCategory(op, listId);
      case PendingOperationType.updateCategory:
        final id = op.targetId!;
        final category = categories[listId]![id];
        if (category != null) {
          categories[listId]![id] = _updatedCategory(category, op.payload);
        }
      case PendingOperationType.deleteCategory:
        categories[listId]!.remove(op.targetId);
        items[listId]!.updateAll(
          (_, item) => item.categoryId == op.targetId
              ? item.copyWith(categoryId: null)
              : item,
        );
      case PendingOperationType.createItem:
        final local = localItems[op.targetId];
        if (local != null) {
          items[listId]!.putIfAbsent(
            local.id,
            () => local.copyWith(categoryId: op.payload['categoryId']),
          );
        }
      case PendingOperationType.updateItem:
        _updateItem(op, listId);
      case PendingOperationType.deleteItem:
        items[listId]!.remove(op.targetId);
      case PendingOperationType.createList || PendingOperationType.deleteList:
        break; // já tratadas
    }
  }

  /// Ajusta a categoria informada na operação, se ela não puder mais ser usada.
  PendingOperation _correct(PendingOperation op, String listId) {
    final categoryId = op.payload['categoryId'] as String?;
    if (categoryId == null) return op;

    String? newId = aliases[categoryId] ?? categoryId;
    final isItem =
        op.type == PendingOperationType.createItem ||
        op.type == PendingOperationType.updateItem;
    if (isItem && !categories[listId]!.containsKey(newId)) newId = null;

    final payload = {...op.payload, 'categoryId': newId};
    if (mapEquals(payload, op.payload)) return op;
    return corrected[op.id] = op.cleared().copyWith(payload: payload);
  }

  void _createCategory(PendingOperation op, String listId) {
    final id = op.targetId!;
    final current = categories[listId]!;
    if (current.containsKey(id)) return;

    // O nome é único em cada lista: o banco recusaria a segunda
    final name = op.payload['name'];
    final sameName = current.values.where((c) => c.name == name).firstOrNull;
    if (sameName != null) {
      aliases[id] = sameName.id;
      obsoleteIds.add(op.id);
      return;
    }
    final local = localCategories[id];
    // O nome pode ter mudado depois, em outra operação
    if (local != null) current[id] = local.copyWith(name: name as String);
  }

  void _updateItem(PendingOperation op, String listId) {
    final id = op.targetId!;
    final current = items[listId]!;
    var item = current[id];
    if (item == null && op.payload['restaurar'] == true) {
      // Excluído em outro aparelho, mas alterado aqui: volta a existir
      final local = localItems[id];
      item = local?.copyWith(
        categoryId: categories[listId]!.containsKey(local.categoryId)
            ? local.categoryId
            : null,
      );
    }
    if (item != null) current[id] = _updatedItem(item, op.payload);
  }

  static ShoppingList _reopened(ShoppingList list) => ShoppingList(
    id: list.id,
    name: list.name,
    ownerId: list.ownerId,
    createdAt: list.createdAt,
    lastModifiedAt: list.lastModifiedAt,
    isFavorite: list.isFavorite,
    itemSort: list.itemSort,
  );

  static Category _updatedCategory(Category category, Row payload) {
    final corHex = payload['newCorHex'] as String?;
    return category.copyWith(
      name: payload['newName'] as String?,
      isCollapsed: payload['newColapsada'] as bool?,
      sortOrder: payload['newOrdem'] as int?,
      corHex: corHex,
      colorValue: corHex == null
          ? null
          : 0xFF000000 |
                int.parse(corHex.substring(corHex.length - 6), radix: 16),
    );
  }

  static ShoppingItem _updatedItem(ShoppingItem item, Row payload) {
    double? money(String key) {
      final cents = payload[key] as int?;
      return cents == null ? null : cents / 100;
    }

    final checkedAt = payload['completoEm'] as String?;
    var updated = item.copyWith(
      name: payload['nome'] as String?,
      isChecked: payload['completo'] as bool?,
      quantityValue: (payload['quantidadeCompra'] as num?)?.toDouble(),
      quantityUnit: payload['unidadeCompra'] as String?,
      priceValue: money('precoCentavos'),
      priceUnit: payload['unidadePreco'] as String?,
      totalValue: money('totalCentavos'),
      origem: payload['origem'] == null
          ? null
          : ItemOrigem.values.byName(payload['origem'] as String),
      ordemDb: payload['ordem'] as int?,
    );
    if (payload.containsKey('categoryId')) {
      updated = updated.copyWith(categoryId: payload['categoryId']);
    }
    if (payload.containsKey('completo')) {
      updated = updated.copyWith(
        checkedAt: checkedAt == null
            ? null
            : DateTime.parse(checkedAt).toLocal(),
      );
    }
    return updated;
  }
}
