import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/item_sort.dart';
import '../state/shopping_list_controller.dart';

/// Escolhe a ordem dos itens da lista aberta.
Future<void> showItemSortSheet(BuildContext context) async {
  final controller = context.read<ShoppingListController>();
  final current = controller.itemSort;

  final chosen = await showModalBottomSheet<ItemSort>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Ordenar itens',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            for (final sort in ItemSort.values)
              ListTile(
                leading: Icon(_iconOf(sort)),
                title: Text(sort.label),
                subtitle: sort == ItemSort.manual
                    ? const Text('Arraste os itens pela alça')
                    : null,
                selected: sort == current,
                trailing: sort == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(context).pop(sort),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Text(
                'Vale para todas as categorias desta lista. Os itens marcados '
                'ficam sempre no fim.',
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (chosen != null) await controller.setItemSort(chosen);
}

IconData _iconOf(ItemSort sort) => switch (sort) {
  ItemSort.oldest => Icons.arrow_downward,
  ItemSort.newest => Icons.arrow_upward,
  ItemSort.nameAsc || ItemSort.nameDesc => Icons.sort_by_alpha,
  ItemSort.manual => Icons.drag_handle,
};
