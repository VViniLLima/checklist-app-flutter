import 'package:flutter/material.dart';
import '../models/category.dart';
import '../models/shopping_item.dart';
import 'category_header.dart';
import 'shopping_item_tile.dart';

/// Widget que representa uma seção completa de categoria
///
/// Inclui:
/// - Header com nome da categoria e botão de colapso
/// - Lista de itens (ordenados automaticamente pelo controller)
/// - Animação de expansão/colapso
class CategorySection extends StatelessWidget {
  final Category? category; // null = "Sem categoria"
  final List<ShoppingItem> items;
  final bool isCollapsed;
  final VoidCallback onToggleCollapse;
  final VoidCallback onAddItem;
  final VoidCallback? onEditCategory; // null para "Sem categoria"
  final Function(String itemId) onToggleItemCheck;
  final Function(String itemId) onDeleteItem;
  final Function(String itemId) onEditItem;
  final Function(String itemId)? onMoveItem;
  final Function(String itemId)? onCopyItem;

  /// Leva um item para outra posição entre os não marcados. Nulo se a ordem não
  /// for manual.
  final void Function(String itemId, int newIndex)? onReorderItem;
  final Function(ShoppingItem item) onSwipeComplete;
  final Function(ShoppingItem item) onSwipeDelete;
  final bool showDragHandle;
  final Widget Function(Widget header)? headerWrapper;
  final Map<String, GlobalKey>? itemKeys;
  final String? highlightedItemId;
  final String? highlightedCategoryId;

  const CategorySection({
    super.key,
    this.category,
    required this.items,
    required this.isCollapsed,
    required this.onToggleCollapse,
    required this.onAddItem,
    this.onEditCategory,
    required this.onToggleItemCheck,
    required this.onEditItem,
    required this.onDeleteItem,
    this.onMoveItem,
    this.onCopyItem,
    this.onReorderItem,
    required this.onSwipeComplete,
    required this.onSwipeDelete,
    this.showDragHandle = false,
    this.headerWrapper,
    this.itemKeys,
    this.highlightedItemId,
    this.highlightedCategoryId,
  });

  @override
  Widget build(BuildContext context) {
    final header = CategoryHeader(
      category: category,
      isCollapsed: isCollapsed,
      onToggleCollapse: onToggleCollapse,
      onAddItem: onAddItem,
      onEditCategory: onEditCategory,
      showDragHandle: showDragHandle,
      isHighlighted:
          highlightedCategoryId == category?.id ||
          (category == null && highlightedCategoryId == 'sem-categoria'),
    );
    final wrappedHeader = headerWrapper != null
        ? headerWrapper!(header)
        : header;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header da categoria
        wrappedHeader,

        // Lista de itens (com animação de colapso)
        AnimatedSize(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          child: isCollapsed
              ? const SizedBox.shrink()
              : Column(
                  children: items.isEmpty
                      ? [
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              'Nenhum item nesta categoria',
                              style: TextStyle(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurface.withOpacity(0.4),
                                fontStyle: FontStyle.italic,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ]
                      : _buildItems(),
                ),
        ),
      ],
    );
  }

  List<Widget> _buildItems() {
    final onReorderItem = this.onReorderItem;
    if (onReorderItem == null) return [for (final i in items) _buildItem(i)];

    // Os marcados ficam no fim e não podem ser arrastados
    final unchecked = [
      for (final item in items)
        if (!item.isChecked) item,
    ];
    return [
      ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        buildDefaultDragHandles: false,
        itemCount: unchecked.length,
        onReorder: (oldIndex, newIndex) => onReorderItem(
          unchecked[oldIndex].id,
          // O índice recebido ainda conta o item na posição antiga
          newIndex > oldIndex ? newIndex - 1 : newIndex,
        ),
        itemBuilder: (context, index) {
          final item = unchecked[index];
          return _buildItem(
            item,
            dragIndex: index,
            onMoveUp: index == 0
                ? null
                : () => onReorderItem(item.id, index - 1),
            onMoveDown: index == unchecked.length - 1
                ? null
                : () => onReorderItem(item.id, index + 1),
          );
        },
      ),
      for (final item in items)
        if (item.isChecked) _buildItem(item),
    ];
  }

  Widget _buildItem(
    ShoppingItem item, {
    int? dragIndex,
    VoidCallback? onMoveUp,
    VoidCallback? onMoveDown,
  }) => ShoppingItemTile(
    key: itemKeys?.putIfAbsent(item.id, () => GlobalKey()) ?? ValueKey(item.id),
    item: item,
    onToggleCheck: () => onToggleItemCheck(item.id),
    onDelete: () => onDeleteItem(item.id),
    onEdit: () => onEditItem(item.id),
    onMove: () => onMoveItem?.call(item.id),
    onCopy: () => onCopyItem?.call(item.id),
    onSwipeComplete: () => onSwipeComplete(item),
    onSwipeDelete: () => onSwipeDelete(item),
    isHighlighted: highlightedItemId == item.id,
    dragIndex: dragIndex,
    onMoveUp: onMoveUp,
    onMoveDown: onMoveDown,
  );
}
