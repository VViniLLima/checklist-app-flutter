import 'package:flutter/foundation.dart' show mapEquals;

import '../data/cloud_account.dart';
import '../data/list_content_copy.dart';
import '../models/category.dart';
import '../models/pending_operation.dart';
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';
import 'sync_operations.dart';

/// Alterações que deixam a nuvem igual ao aparelho, para as listas ativas.
///
/// Usado uma única vez por conta, antes da primeira leitura da nuvem. Até então
/// cada lista só existia no aparelho em que foi criada, e versões antigas
/// deixaram de enviar parte das alterações: o aparelho é que está certo.
///
/// Listas que só existem na nuvem não são alteradas.
List<PendingOperation> reconcileOperations({
  required List<ShoppingList> lists,
  required Map<String, ListContent> contents,
  required CloudAccount cloud,
  required String userId,
}) {
  final cloudLists = {for (final list in cloud.lists) list.id: list};
  final operations = <PendingOperation>[];

  for (final list in lists) {
    if (list.isCompleted) continue;
    final local = contents[list.id]!;
    final cloudList = cloudLists[list.id];
    if (cloudList == null) {
      operations.addAll(
        uploadListOperations(
          list: list,
          categories: local.categories,
          items: local.items,
          userId: userId,
        ),
      );
    } else if (!cloudList.isCompleted) {
      operations.addAll(
        _listChanges(
          list,
          local,
          cloudList,
          cloud.contents[list.id]!,
          cloud.removedItemIds,
        ),
      );
    }
  }
  return operations;
}

List<PendingOperation> _listChanges(
  ShoppingList list,
  ListContent local,
  ShoppingList cloudList,
  ListContent cloud,
  Set<String> removedItemIds,
) {
  final categories = local.categories.where((c) => c.id != semCategoriaId);
  final categoryIds = {for (final c in categories) c.id};
  final itemIds = {for (final i in local.items) i.id};
  final cloudCategories = {for (final c in cloud.categories) c.id: c};
  final cloudItems = {for (final i in cloud.items) i.id: i};

  return [
    if (list.name != cloudList.name)
      syncOperation(PendingOperationType.renameList, {
        'listId': list.id,
        'newName': list.name,
      }),
    if (list.isFavorite != cloudList.isFavorite)
      syncOperation(PendingOperationType.updateList, {
        'listId': list.id,
        'favorita': list.isFavorite,
      }),

    // Exclusões primeiro: liberam nomes de categoria, que são únicos por lista
    for (final item in cloud.items)
      if (!itemIds.contains(item.id))
        syncOperation(PendingOperationType.deleteItem, {
          'itemId': item.id,
          'listId': list.id,
        }),
    for (final category in cloud.categories)
      if (!categoryIds.contains(category.id))
        syncOperation(PendingOperationType.deleteCategory, {
          'categoryId': category.id,
          'listId': list.id,
        }),

    for (final category in categories)
      if (cloudCategories[category.id] case final current?)
        ..._categoryChanges(category, current, list.id)
      else
        createCategoryOperation(category, list.id),

    for (final item in local.items)
      if (cloudItems[item.id] case final current?)
        ..._itemChanges(item, current, list.id)
      else if (removedItemIds.contains(item.id))
        _updateItem(item, list.id, restore: true)
      else
        createItemOperation(item, list.id),
  ];
}

List<PendingOperation> _categoryChanges(
  Category local,
  Category cloud,
  String listId,
) {
  final isEqual =
      local.name == cloud.name &&
      colorToHex(local.colorValue) == colorToHex(cloud.colorValue) &&
      local.isCollapsed == cloud.isCollapsed &&
      local.sortOrder == cloud.sortOrder;
  return [
    if (!isEqual)
      syncOperation(PendingOperationType.updateCategory, {
        'categoryId': local.id,
        'listId': listId,
        'newName': local.name,
        'newCorHex': colorToHex(local.colorValue),
        'newColapsada': local.isCollapsed,
        'newOrdem': local.sortOrder,
      }),
  ];
}

List<PendingOperation> _itemChanges(
  ShoppingItem local,
  ShoppingItem cloud,
  String listId,
) {
  Map<String, dynamic> state(ShoppingItem item) =>
      createItemOperation(item, listId).payload..remove('completoEm');
  return [
    if (!mapEquals(state(local), state(cloud))) _updateItem(local, listId),
  ];
}

PendingOperation _updateItem(
  ShoppingItem item,
  String listId, {
  bool restore = false,
}) => syncOperation(PendingOperationType.updateItem, {
  ...createItemOperation(item, listId).payload..remove('id'),
  'itemId': item.id,
  'fatorConversao': ShoppingItem.conversionFactor(
    item.quantityUnit,
    item.priceUnit,
  ),
  if (restore) 'restaurar': true,
});
