import '../data/list_content_copy.dart';
import '../models/shopping_item.dart';

/// Item já usado em alguma lista, com os dados da última vez.
class ItemSuggestion {
  final String name;
  final double quantity;
  final String unit;

  /// Nome da categoria da última vez. Nulo se estava em "Sem categoria".
  final String? categoryName;

  const ItemSuggestion({
    required this.name,
    required this.quantity,
    required this.unit,
    this.categoryName,
  });
}

/// Texto para comparação: sem acentos, maiúsculas nem espaços extras.
String normalizeName(String text) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final buffer = StringBuffer();
  for (final char
      in text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ').split('')) {
    final index = from.indexOf(char);
    buffer.write(index < 0 ? char : to[index]);
  }
  return buffer.toString();
}

/// Reúne os itens de [contents], dos mais usados para os menos usados. Em caso
/// de empate, os mais recentes vêm antes.
List<ItemSuggestion> buildItemSuggestions(Iterable<ListContent> contents) {
  final uses = <String, int>{};
  final latest = <String, (ShoppingItem, String?)>{};
  for (final content in contents) {
    final categoryNames = {for (final c in content.categories) c.id: c.name};
    for (final item in content.items) {
      final key = normalizeName(item.name);
      if (key.isEmpty) continue;
      uses[key] = (uses[key] ?? 0) + 1;
      final current = latest[key];
      if (current == null || item.createdAt.isAfter(current.$1.createdAt)) {
        latest[key] = (item, categoryNames[item.categoryId]);
      }
    }
  }
  final keys = latest.keys.toList()
    ..sort((a, b) {
      final byUse = uses[b]!.compareTo(uses[a]!);
      return byUse != 0
          ? byUse
          : latest[b]!.$1.createdAt.compareTo(latest[a]!.$1.createdAt);
    });
  return [
    for (final key in keys)
      if (latest[key] case (final item, final categoryName))
        ItemSuggestion(
          name: item.name.trim(),
          quantity: item.quantityValue > 0 ? item.quantityValue : 1,
          unit: item.quantityUnit,
          categoryName: categoryName,
        ),
  ];
}

/// Sugestões para o que foi digitado, sem os itens que já estão na lista.
///
/// As que começam com o texto vêm antes das que só o contêm.
List<ItemSuggestion> filterItemSuggestions(
  List<ItemSuggestion> suggestions,
  String query, {
  required Set<String> namesInList,
  int limit = 6,
}) {
  final text = normalizeName(query);
  final startsWith = <ItemSuggestion>[];
  final contains = <ItemSuggestion>[];
  for (final suggestion in suggestions) {
    final name = normalizeName(suggestion.name);
    if (namesInList.contains(name)) continue;
    if (name.startsWith(text)) {
      startsWith.add(suggestion);
    } else if (name.contains(text)) {
      contains.add(suggestion);
    }
  }
  return [...startsWith, ...contains].take(limit).toList();
}
