import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/shopping_item.dart';
import '../state/shopping_list_controller.dart';
import 'item_details_form.dart';

/// Edita todos os campos de um item.
Future<void> showEditItemSheet(BuildContext context, ShoppingItem item) =>
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => EditItemSheet(item: item),
    );

class EditItemSheet extends StatefulWidget {
  final ShoppingItem item;

  const EditItemSheet({super.key, required this.item});

  @override
  State<EditItemSheet> createState() => _EditItemSheetState();
}

class _EditItemSheetState extends State<EditItemSheet> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.item.name);
  late ItemDetails _details = ItemDetails.of(widget.item);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    context.read<ShoppingListController>().editItem(
      widget.item.id,
      name: _name.text.trim(),
      quantityValue: _details.quantity,
      quantityUnit: _details.quantityUnit,
      priceValue: _details.price,
      priceUnit: _details.priceUnit,
      totalValue: _details.total,
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          16,
          24,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Editar item', style: textTheme.titleLarge),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Fechar',
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Nome do item',
                  prefixIcon: Icon(Icons.shopping_basket_outlined),
                  border: OutlineInputBorder(),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'O nome do item não pode ser vazio.'
                    : null,
              ),
              const SizedBox(height: 16),
              ItemDetailsForm(
                initial: _details,
                autofocusPrice: true,
                onChanged: (details) => _details = details,
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _save,
                child: const Text('Salvar alterações'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
