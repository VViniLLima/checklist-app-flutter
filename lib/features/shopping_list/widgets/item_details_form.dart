import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/utils/currency.dart';
import '../models/shopping_item.dart';
import 'quantity_stepper.dart';

/// Quantidade e preço de um item.
class ItemDetails {
  final double quantity;
  final String quantityUnit;
  final double price;
  final String priceUnit;

  const ItemDetails({
    this.quantity = 1,
    this.quantityUnit = 'und',
    this.price = 0,
    this.priceUnit = 'und',
  });

  ItemDetails.of(ShoppingItem item)
    : quantity = item.quantityValue > 0 ? item.quantityValue : 1,
      quantityUnit = item.quantityUnit,
      price = item.priceValue,
      priceUnit = item.priceUnit;

  double get total =>
      ShoppingItem.calculateTotal(quantity, quantityUnit, price, priceUnit);

  bool get hasIncompatibleUnits =>
      price > 0 && ShoppingItem.conversionFactor(quantityUnit, priceUnit) == 0;

  ItemDetails copyWith({
    double? quantity,
    String? quantityUnit,
    double? price,
    String? priceUnit,
  }) => ItemDetails(
    quantity: quantity ?? this.quantity,
    quantityUnit: quantityUnit ?? this.quantityUnit,
    price: price ?? this.price,
    priceUnit: priceUnit ?? this.priceUnit,
  );
}

/// Campos de quantidade, unidade e preço, com o total calculado.
///
/// Para voltar aos valores iniciais, troque a [key].
class ItemDetailsForm extends StatefulWidget {
  final ItemDetails initial;
  final ValueChanged<ItemDetails> onChanged;
  final bool autofocusPrice;

  const ItemDetailsForm({
    super.key,
    required this.initial,
    required this.onChanged,
    this.autofocusPrice = false,
  });

  @override
  State<ItemDetailsForm> createState() => _ItemDetailsFormState();
}

class _ItemDetailsFormState extends State<ItemDetailsForm> {
  late ItemDetails _details = widget.initial;
  late final _price = TextEditingController(
    text: _formatPrice(widget.initial.price),
  );

  static String _formatPrice(double value) =>
      value.toStringAsFixed(2).replaceAll('.', ',');

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  void _update(ItemDetails details) {
    setState(() => _details = details);
    widget.onChanged(details);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final total = _details.total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: _Labeled(
                label: 'Quantidade',
                child: QuantityStepper(
                  value: _details.quantity,
                  onChanged: (value) =>
                      _update(_details.copyWith(quantity: value)),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: _Labeled(
                label: 'Unid.',
                child: _UnitDropdown(
                  value: _details.quantityUnit,
                  onChanged: (unit) => _update(
                    _details.copyWith(quantityUnit: unit, priceUnit: unit),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: _Labeled(
                label: 'Preço',
                child: ItemFieldBox(
                  icon: Icons.attach_money_rounded,
                  child: TextField(
                    controller: _price,
                    autofocus: widget.autofocusPrice,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [CurrencyInputFormatter()],
                    onChanged: (text) => _update(
                      _details.copyWith(
                        price: CurrencyInputFormatter.parse(text),
                      ),
                    ),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 12),
                    ),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: _Labeled(
                label: 'por',
                child: _UnitDropdown(
                  value: _details.priceUnit,
                  onChanged: (unit) =>
                      _update(_details.copyWith(priceUnit: unit)),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.primary.withOpacity(0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colorScheme.primary.withOpacity(0.1)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Total do item:',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatCurrency(total),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: total > 0
                          ? colorScheme.primary
                          : colorScheme.onSurface.withOpacity(0.4),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_details.hasIncompatibleUnits)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Não há como calcular o total de "${_details.quantityUnit}" com '
              'preço por "${_details.priceUnit}".',
              style: TextStyle(color: colorScheme.error, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }
}

class _Labeled extends StatelessWidget {
  final String label;
  final Widget child;

  const _Labeled({required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class _UnitDropdown extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;

  const _UnitDropdown({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ItemFieldBox(
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          items: [
            for (final unit in {...ShoppingItem.units, value})
              DropdownMenuItem(value: unit, child: Text(unit)),
          ],
          onChanged: (unit) {
            if (unit != null) onChanged(unit);
          },
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w500,
            color: theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// Moldura dos campos do item, igual à do [QuantityStepper].
class ItemFieldBox extends StatelessWidget {
  final Widget child;
  final IconData? icon;

  const ItemFieldBox({super.key, required this.child, this.icon});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withOpacity(0.2)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: EdgeInsets.symmetric(horizontal: icon != null ? 0 : 16),
      child: Row(
        children: [
          if (icon != null)
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 8),
              child: Icon(icon, size: 20, color: colorScheme.onSurfaceVariant),
            ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Formata a digitação como moeda: cada dígito entra pelos centavos.
class CurrencyInputFormatter extends TextInputFormatter {
  static double parse(String text) =>
      (double.tryParse(text.replaceAll(RegExp(r'\D'), '')) ?? 0) / 100;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;
    final text = parse(newValue.text).toStringAsFixed(2).replaceAll('.', ',');
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
