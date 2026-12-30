import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/utils/quantity.dart';
import '../models/shopping_item.dart';
import '../services/item_suggestions.dart';
import '../state/shopping_list_controller.dart';
import 'item_details_form.dart';

/// Adiciona vários itens em sequência à categoria [categoryId].
Future<void> showAddItemsSheet(BuildContext context, String? categoryId) =>
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) =>
          AddItemsSheet(categoryId: normalizeCategoryId(categoryId)),
    );

class AddItemsSheet extends StatefulWidget {
  /// Nulo para "Sem categoria".
  final String? categoryId;

  const AddItemsSheet({super.key, required this.categoryId});

  @override
  State<AddItemsSheet> createState() => _AddItemsSheetState();
}

class _AddItemsSheetState extends State<AddItemsSheet> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _lateText = _LateTextFilter();
  List<ItemSuggestion> _suggestions = const [];
  ItemDetails _details = const ItemDetails();
  bool _showDetails = false;
  int _formVersion = 0;

  int _addedCount = 0;
  String? _lastAdded;

  @override
  void initState() {
    super.initState();
    _loadSuggestions();
  }

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  Future<void> _loadSuggestions() async {
    final suggestions = await context
        .read<ShoppingListController>()
        .loadItemSuggestions();
    if (mounted) setState(() => _suggestions = suggestions);
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      _nameFocus.requestFocus();
      return;
    }
    _add(name, _details, widget.categoryId);
  }

  void _add(String name, ItemDetails details, String? categoryId) {
    final controller = context.read<ShoppingListController>();
    controller.addItem(
      name,
      categoryId,
      quantityValue: details.quantity,
      quantityUnit: details.quantityUnit,
      priceValue: details.price,
      priceUnit: details.priceUnit,
      totalValue: details.total,
    );
    setState(() {
      _addedCount++;
      final category = categoryId == widget.categoryId
          ? null
          : _categoryName(controller, categoryId);
      _lastAdded = category == null
          ? '"$name" adicionado'
          : '"$name" adicionado em $category';
      _setDetails(const ItemDetails());
      _lateText.expect(_name.text);
      _name.clear();
    });
    _nameFocus.requestFocus();
  }

  void _setDetails(ItemDetails details) {
    _details = details;
    _formVersion++;
  }

  void _useSuggestion(ItemSuggestion suggestion) {
    final details = ItemDetails(
      quantity: suggestion.quantity,
      quantityUnit: suggestion.unit,
      priceUnit: suggestion.unit,
    );
    // Com os detalhes abertos, preenche para o usuário completar
    if (_showDetails) {
      setState(() {
        _name.text = suggestion.name;
        _setDetails(details);
      });
      return;
    }
    _add(suggestion.name, details, _categoryFor(suggestion));
  }

  /// Em "Sem categoria", usa a da última vez se ela existir nesta lista.
  String? _categoryFor(ItemSuggestion suggestion) {
    final name = suggestion.categoryName;
    if (widget.categoryId != null || name == null) return widget.categoryId;
    return context
        .read<ShoppingListController>()
        .categories
        .where((c) => normalizeName(c.name) == normalizeName(name))
        .firstOrNull
        ?.id;
  }

  static String _categoryName(ShoppingListController controller, String? id) =>
      controller.categories.where((c) => c.id == id).firstOrNull?.name ??
      'Sem categoria';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final controller = context.watch<ShoppingListController>();
    final namesInList = {
      for (final item in controller.allItems) normalizeName(item.name),
    };

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          16,
          24,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Adicionar itens', style: textTheme.titleLarge),
                      Text(
                        _categoryName(controller, widget.categoryId),
                        style: textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Concluir'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              focusNode: _nameFocus,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              inputFormatters: [_lateText],
              // Definido aqui para o teclado não fechar entre um item e outro
              onEditingComplete: _submit,
              decoration: InputDecoration(
                hintText: 'Ex: Arroz, Feijão...',
                prefixIcon: const Icon(Icons.shopping_basket_outlined),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    Icons.add_circle,
                    color: theme.colorScheme.primary,
                  ),
                  tooltip: 'Adicionar',
                  onPressed: _submit,
                ),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: _name,
              builder: (context, value, _) =>
                  _buildHints(context, value.text, namesInList),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() {
                  _showDetails = !_showDetails;
                  if (!_showDetails) _setDetails(const ItemDetails());
                }),
                icon: Icon(
                  _showDetails ? Icons.expand_less : Icons.expand_more,
                ),
                label: Text(_showDetails ? 'Menos detalhes' : 'Mais detalhes'),
              ),
            ),
            if (_showDetails) ...[
              ItemDetailsForm(
                key: ValueKey(_formVersion),
                initial: _details,
                onChanged: (details) => _details = details,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _submit,
                child: const Text('Adicionar item'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Avisos e sugestões para o texto digitado.
  Widget _buildHints(
    BuildContext context,
    String text,
    Set<String> namesInList,
  ) {
    final theme = Theme.of(context);
    final isRepeated = namesInList.contains(normalizeName(text));
    final suggestions = filterItemSuggestions(
      _suggestions,
      text,
      namesInList: namesInList,
    );
    final lastAdded = _lastAdded;
    final (icon, message) = isRepeated
        ? (Icons.info_outline, 'Já existe um item com esse nome na lista.')
        : lastAdded != null && text.isEmpty
        ? (
            Icons.check_circle_outline,
            _addedCount == 1
                ? lastAdded
                : '$lastAdded. Você já adicionou $_addedCount itens agora.',
          )
        : (null, null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Icon(icon, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(message, style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
          ),
        if (suggestions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              children: [
                for (final s in suggestions)
                  ActionChip(
                    avatar: const Icon(Icons.history, size: 18),
                    label: Text(
                      s.quantity == 1 && s.unit == 'und'
                          ? s.name
                          : '${s.name}, ${formatQuantity(s.quantity)} ${s.unit}',
                    ),
                    onPressed: () => _useSuggestion(s),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Ignora o texto que o teclado devolve depois que o campo é limpo.
///
/// Alguns teclados, como o da Samsung, confirmam a palavra em composição após o
/// "concluído". O nome recém-adicionado voltaria ao campo e pareceria repetido.
class _LateTextFilter extends TextInputFormatter {
  static const _window = Duration(seconds: 1);

  String _cleared = '';
  DateTime _clearedAt = DateTime(0);

  /// Chamado ao limpar o campo, com o texto que ele tinha.
  void expect(String text) {
    _cleared = text;
    _clearedAt = DateTime.now();
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final isLate =
        _cleared.isNotEmpty &&
        oldValue.text.isEmpty &&
        newValue.text.startsWith(_cleared) &&
        DateTime.now().difference(_clearedAt) < _window;
    if (!isLate) return newValue;

    // Mantém o que já foi digitado do próximo item
    final text = newValue.text.substring(_cleared.length).trimLeft();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
