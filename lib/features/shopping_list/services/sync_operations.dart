import 'package:uuid/uuid.dart';

import '../models/category.dart';
import '../models/pending_operation.dart';
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';

const _uuid = Uuid();

/// ID único para uma operação da fila.
String newOperationId() => 'op-${_uuid.v4()}';

int _toCents(double value) => (value * 100).round();

/// Cor no formato `#RRGGBB`.
String _corHex(Category category) =>
    '#${(category.colorValue & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Cria a lista no banco com o mesmo ID usado no aparelho.
PendingOperation createListOperation(
  ShoppingList list, {
  required String userId,
  String origem = 'manual',
}) => PendingOperation(
  id: newOperationId(),
  type: PendingOperationType.createList,
  payload: {
    'id': list.id,
    'userId': userId,
    'name': list.name,
    'origem': origem,
  },
  timestamp: DateTime.now(),
);

/// Cria a categoria no banco com o mesmo ID usado no aparelho.
PendingOperation createCategoryOperation(Category category, String listId) =>
    PendingOperation(
      id: newOperationId(),
      type: PendingOperationType.createCategory,
      payload: {
        'id': category.id,
        'listId': listId,
        'name': category.name,
        'corHex': _corHex(category),
        'ordem': category.sortOrder,
        'colapsada': category.isCollapsed,
      },
      timestamp: DateTime.now(),
    );

/// Cria o item no banco com o mesmo ID usado no aparelho.
PendingOperation createItemOperation(ShoppingItem item, String listId) =>
    PendingOperation(
      id: newOperationId(),
      type: PendingOperationType.createItem,
      payload: {
        'id': item.id,
        'listId': listId,
        'categoryId': item.categoryId,
        'nome': item.name,
        // O banco exige quantidade maior que zero; itens antigos podem ter zero
        'quantidadeCompra': item.quantityValue > 0 ? item.quantityValue : 1.0,
        'unidadeCompra': item.quantityUnit,
        'precoCentavos': _toCents(item.priceValue),
        'unidadePreco': item.priceUnit,
        'totalCentavos': _toCents(item.totalValue),
        'completo': item.isChecked,
        'completoEm': item.checkedAt?.toUtc().toIso8601String(),
        'origem': item.origem.name,
        'ordem': item.ordemDb,
      },
      timestamp: DateTime.now(),
    );

/// Operações para enviar uma lista inteira, na ordem exigida pelo banco:
/// lista, categorias e itens.
List<PendingOperation> uploadListOperations({
  required ShoppingList list,
  required List<Category> categories,
  required List<ShoppingItem> items,
  required String userId,
  String origem = 'manual',
}) => [
  createListOperation(list, userId: userId, origem: origem),
  for (final category in categories)
    if (category.id != semCategoriaId)
      createCategoryOperation(category, list.id),
  for (final item in items) createItemOperation(item, list.id),
];
