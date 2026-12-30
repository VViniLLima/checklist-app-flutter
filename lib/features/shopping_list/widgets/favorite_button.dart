import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/shopping_list.dart';
import '../state/shopping_list_controller.dart';

/// Marca ou desmarca a lista como favorita.
class FavoriteButton extends StatelessWidget {
  final ShoppingList list;

  const FavoriteButton({super.key, required this.list});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: list.isFavorite ? 'Remover dos favoritos' : 'Favoritar',
    onPressed: () =>
        context.read<ShoppingListController>().toggleFavorite(list.id),
    // A forma também muda, para não depender só da cor
    icon: Icon(
      list.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      color: list.isFavorite
          ? Theme.of(context).colorScheme.error
          : Theme.of(context).colorScheme.onSurfaceVariant,
      size: 22,
    ),
  );
}
