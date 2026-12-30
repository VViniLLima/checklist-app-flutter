import 'package:uuid/uuid.dart';

import '../models/category.dart';
import '../models/pending_operation.dart';
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';

const _uuid = Uuid();

/// ID único para uma operação da fila.
String newOperationId() => 'op-${_uuid.v4()}';

/// Alteração a ser enviada ao banco.
PendingOperation syncOperation(
  PendingOperationType type,
  Map<String, dynamic> payload,
) => PendingOperation(
  id: newOperationId(),
  type: type,
  payload: payload,
  timestamp: DateTime.now(),
);

/// Valor em centavos (ex.: 2.50 → 250).
int toCents(double value) => (value * 100).round();

/// Cor no formato `#RRGGBB`.
String colorToHex(int colorValue) =>
    '#${(colorValue & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Cria a lista no banco com o mesmo ID usado no aparelho.
PendingOperation createListOperation(
  ShoppingList list, {
  required String userId,
  String origem = 'manual',
}) => syncOperation(PendingOperationType.createList, {
  'id': list.id,
  'userId': userId,
  'name': list.name,
  'origem': origem,
  'favorita': list.isFavorite,
  'ordenacao': list.itemSort.code,
});

/// Cria a categoria no banco com o mesmo ID usado no aparelho.
PendingOperation createCategoryOperation(Category category, String listId) =>
    syncOperation(PendingOperationType.createCategory, {
      'id': category.id,
      'listId': listId,
      'name': category.name,
      'corHex': colorToHex(category.colorValue),
      'ordem': category.sortOrder,
      'colapsada': category.isCollapsed,
    });

/// Cria o item no banco com o mesmo ID usado no aparelho.
PendingOperation createItemOperation(ShoppingItem item, String listId) =>
    syncOperation(PendingOperationType.createItem, {
      'id': item.id,
      'listId': listId,
      'categoryId': item.categoryId,
      'nome': item.name,
      // O banco exige quantidade maior que zero; itens antigos podem ter zero
      'quantidadeCompra': item.quantityValue > 0 ? item.quantityValue : 1.0,
      'unidadeCompra': item.quantityUnit,
      'precoCentavos': toCents(item.priceValue),
      'unidadePreco': item.priceUnit,
      'totalCentavos': toCents(item.totalValue),
      'completo': item.isChecked,
      'completoEm': item.checkedAt?.toUtc().toIso8601String(),
      'origem': item.origem.name,
      'ordem': item.ordemDb,
    });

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

/// Registra a compra no histórico e marca a lista como finalizada.
PendingOperation finalizeListOperation(ShoppingList list) =>
    syncOperation(PendingOperationType.finalizeList, {
      'listId': list.id,
      'local': list.purchaseLocation ?? '',
      'data': (list.purchaseDate ?? list.lastModifiedAt).toIso8601String(),
      'valorTotalCentavos': toCents(list.totalSpent ?? 0),
      'finalizadoEm': list.lastModifiedAt.toUtc().toIso8601String(),
    });
