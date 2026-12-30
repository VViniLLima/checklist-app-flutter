import 'package:flutter/material.dart';
import '../../../core/utils/currency.dart';
import '../../../core/utils/quantity.dart';
import '../models/shopping_item.dart';
import '../../../core/widgets/shrink_text.dart';

/// Widget que exibe um item individual da lista de compras
///
/// Comportamento ao marcar:
/// - Checkbox fica verde com check
/// - Texto fica tachado (line-through)
/// - Background fica mais claro (indicando "concluído")
/// - Item é automaticamente reordenado para o fim (via controller)
///
/// Tocar no item abre a edição. O botão de três pontos e o toque longo abrem o
/// menu com todas as ações; arrastar para os lados conclui ou exclui.
class ShoppingItemTile extends StatelessWidget {
  final ShoppingItem item;
  final VoidCallback onToggleCheck;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback? onMove;
  final VoidCallback? onCopy;
  final VoidCallback onSwipeComplete;
  final VoidCallback onSwipeDelete;
  final bool isHighlighted;

  /// Posição na lista reordenável. Nula se o item não puder ser arrastado.
  final int? dragIndex;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  const ShoppingItemTile({
    super.key,
    required this.item,
    required this.onToggleCheck,
    required this.onDelete,
    required this.onEdit,
    this.onMove,
    this.onCopy,
    required this.onSwipeComplete,
    required this.onSwipeDelete,
    this.isHighlighted = false,
    this.dragIndex,
    this.onMoveUp,
    this.onMoveDown,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // Functional colors from design system (Success Green: #10B981, Error Coral: #E05252)
    const successColor = Color(0xFF10B981);
    const errorColor = Color(0xFFE05252);

    final largeText = hasLargeText(context);
    final price = ShrinkText(
      formatCurrency(item.totalValue),
      style: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
        color: item.isChecked
            ? colorScheme.onSurfaceVariant
            : colorScheme.onSurface,
      ),
    );

    return Dismissible(
      key: ValueKey(item.id),
      direction: DismissDirection.horizontal,
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          if (item.isChecked) return false;
          onSwipeComplete();
          return false;
        }
        return true;
      },
      onDismissed: (direction) {
        if (direction == DismissDirection.endToStart) {
          onSwipeDelete();
        }
      },
      background: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: successColor,
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.centerLeft,
        child: Row(
          children: const [
            Icon(Icons.check_circle_outline, color: Colors.white),
            SizedBox(width: 8),
            Text(
              'Concluir',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      secondaryBackground: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: errorColor,
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.centerRight,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: const [
            Icon(Icons.delete_outline, color: Colors.white),
            SizedBox(width: 8),
            Text(
              'Excluir',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      child: InkWell(
        onTap: onEdit,
        onLongPress: () => _showMenu(context),
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
          decoration: BoxDecoration(
            color: isHighlighted
                ? colorScheme.primary.withOpacity(0.15)
                : item.isChecked
                ? colorScheme.surfaceVariant.withOpacity(0.3)
                : colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isHighlighted
                  ? colorScheme.primary
                  : item.isChecked
                  ? colorScheme.outline.withOpacity(0.05)
                  : colorScheme.outline.withOpacity(0.1),
              width: isHighlighted ? 2 : 1,
            ),
            boxShadow: [
              if (!item.isChecked)
                BoxShadow(
                  color: Colors.black.withOpacity(
                    theme.brightness == Brightness.light ? 0.02 : 0.1,
                  ),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            child: Row(
              children: [
                if (dragIndex case final index?)
                  ReorderableDragStartListener(
                    index: index,
                    child: Semantics(
                      label: 'Arrastar ${item.name}',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 12,
                        ),
                        child: Icon(
                          Icons.drag_handle,
                          size: 22,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                Checkbox(
                  value: item.isChecked,
                  semanticLabel: item.name,
                  onChanged: (_) => onToggleCheck(),
                  activeColor: successColor,
                  checkColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                          decoration: item.isChecked
                              ? TextDecoration.lineThrough
                              : null,
                          color: item.isChecked
                              ? colorScheme.onSurfaceVariant
                              : colorScheme.onSurface,
                        ),
                      ),
                      if (item.quantityValue > 0)
                        Text(
                          '${formatQuantity(item.quantityValue)} ${item.quantityUnit}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (item.totalValue > 0 && largeText) price,
                    ],
                  ),
                ),
                if (item.totalValue > 0 && !largeText)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.34,
                    ),
                    child: price,
                  ),
                IconButton(
                  icon: Icon(
                    Icons.more_vert,
                    size: 20,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  onPressed: () => _showMenu(context),
                  tooltip: 'Ações do item',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showMenu(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      // Rola se o texto grande do aparelho não couber na tela
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.outline.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              ListTile(
                leading: Icon(
                  item.isChecked
                      ? Icons.radio_button_unchecked
                      : Icons.check_circle_outline,
                ),
                title: Text(item.isChecked ? 'Desmarcar' : 'Concluir'),
                onTap: () {
                  Navigator.pop(context);
                  onToggleCheck();
                },
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Editar'),
                onTap: () {
                  Navigator.pop(context);
                  onEdit();
                },
              ),
              for (final (action, icon, label) in [
                (onMoveUp, Icons.arrow_upward, 'Subir'),
                (onMoveDown, Icons.arrow_downward, 'Descer'),
              ])
                if (action != null)
                  ListTile(
                    leading: Icon(icon),
                    title: Text(label),
                    onTap: () {
                      Navigator.pop(context);
                      action();
                    },
                  ),
              ListTile(
                leading: const Icon(Icons.move_to_inbox_outlined),
                title: const Text('Mover'),
                onTap: () {
                  Navigator.pop(context);
                  onMove?.call();
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: const Text('Copiar'),
                onTap: () {
                  Navigator.pop(context);
                  onCopy?.call();
                },
              ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: colorScheme.error),
                title: Text(
                  'Excluir',
                  style: TextStyle(color: colorScheme.error),
                ),
                onTap: () {
                  Navigator.pop(context);
                  onDelete();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
