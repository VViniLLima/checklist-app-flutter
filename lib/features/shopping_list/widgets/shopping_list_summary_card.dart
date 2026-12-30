import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/shopping_list_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency.dart';
import 'item_sort_sheet.dart';
import '../../../core/widgets/shrink_text.dart';

/// Widget compacto do cartão de resumo da lista de compras
/// Optimizado para telas pequenas com layout de duas linhas
class ShoppingListSummaryCard extends StatelessWidget {
  final VoidCallback? onRename;
  final VoidCallback? onBack;

  const ShoppingListSummaryCard({super.key, this.onRename, this.onBack});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final controller = context.watch<ShoppingListController>();
    final listName = controller.activeList?.name ?? 'Lista de Compras';

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
      decoration: BoxDecoration(
        color: AppColors.primary,
        image: const DecorationImage(
          image: AssetImage('assets/Images/Asset 1.png'),
          fit: BoxFit.cover,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: colorScheme.primary.withOpacity(0.2),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Row 0: List Name and Actions
          Row(
            children: [
              if (onBack != null)
                IconButton(
                  tooltip: 'Voltar',
                  icon: const Icon(
                    Icons.arrow_back_ios_new_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  onPressed: onBack,
                ),
              Expanded(
                child: Text(
                  listName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.sort, color: Colors.white, size: 22),
                tooltip: 'Ordenar itens',
                onPressed: controller.activeList == null
                    ? null
                    : () => showItemSortSheet(context),
              ),
              if (onRename != null)
                IconButton(
                  tooltip: 'Renomear lista',
                  icon: const Icon(
                    Icons.edit_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                  onPressed: onRename,
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Row 1: Ratio and Progress
          Row(
            children: [
              Text(
                '${controller.checkedItemsCount}/${controller.totalItemsCount}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    value: controller.progressRatio,
                    backgroundColor: Colors.white.withOpacity(0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      colorScheme.secondary, // Accent Turquoise for progress
                    ),
                    minHeight: 6,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Row 2: Budget Metrics
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: _buildMetric('ESTIMADO', controller.estimatedTotal),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: _buildMetric(
                  'NO CARRINHO',
                  controller.cartTotal,
                  isBold: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetric(String label, double value, {bool isBold = false}) {
    return Column(
      crossAxisAlignment: label == 'ESTIMADO'
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withOpacity(0.85),
            fontSize: 9,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5,
          ),
        ),
        ShrinkText(
          formatCurrency(value),
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
