import '../models/category.dart';
import '../models/shopping_item.dart';

/// Conteúdo de uma lista: categorias e itens.
typedef ListContent = ({List<Category> categories, List<ShoppingItem> items});

/// Associa [content] à lista [listId], trocando IDs e mantendo as referências
/// entre itens e categorias.
///
/// Itens que apontam para uma categoria inexistente ficam sem categoria.
ListContent remapListContent(
  ListContent content, {
  required String listId,
  required String Function(String id) categoryId,
  required String Function(String id) itemId,
}) {
  final newCategoryIds = {
    for (final category in content.categories)
      if (category.id != semCategoriaId) category.id: categoryId(category.id),
  };

  return (
    categories: [
      for (final category in content.categories)
        category.copyWith(id: newCategoryIds[category.id] ?? category.id),
    ],
    items: [
      for (final item in content.items)
        item.copyWith(
          id: itemId(item.id),
          listId: listId,
          categoryId: newCategoryIds[item.categoryId],
        ),
    ],
  );
}
