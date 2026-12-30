import '../models/category.dart';
import '../models/item_sort.dart';
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';
import 'list_content_copy.dart';

typedef Row = Map<String, dynamic>;

DateTime _date(Object? value) => DateTime.parse(value! as String).toLocal();

DateTime _latest(DateTime a, DateTime b) => a.isAfter(b) ? a : b;

/// Listas de uma conta como estão no Supabase.
class CloudAccount {
  final List<ShoppingList> lists;

  /// Categorias e itens de cada lista, sem os itens removidos.
  final Map<String, ListContent> contents;

  /// Itens removidos. Preenchido só quando solicitado na leitura.
  final Set<String> removedItemIds;

  CloudAccount._(this.lists, this.contents, this.removedItemIds);

  factory CloudAccount.fromRows({
    required List<Row> lists,
    required List<Row> categories,
    required List<Row> items,
    required List<Row> history,
  }) {
    final purchases = {for (final row in history) row['lista_id']: row};
    final contents = <String, ListContent>{
      for (final row in lists)
        row['id'] as String: (
          categories: <Category>[],
          items: <ShoppingItem>[],
        ),
    };

    for (final row in categories) {
      contents[row['lista_id']]?.categories.add(_category(row));
    }
    for (final content in contents.values) {
      content.categories.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    }

    final removed = <String>{};
    final lastChanges = <Object?, DateTime>{};
    for (final row in items) {
      if (row['removido_em'] != null) {
        removed.add(row['id'] as String);
        continue;
      }
      final content = contents[row['lista_id']];
      if (content == null) continue;
      content.items.add(_item(row, content.categories));
      final changedAt = _date(row['atualizado_em']);
      lastChanges.update(
        row['lista_id'],
        (current) => _latest(current, changedAt),
        ifAbsent: () => changedAt,
      );
    }
    for (final content in contents.values) {
      content.items.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }

    return CloudAccount._(
      [
        for (final row in lists)
          _list(row, purchases[row['id']], lastChanges[row['id']]),
      ],
      contents,
      removed,
    );
  }

  static ShoppingList _list(Row row, Row? purchase, DateTime? lastItemChange) {
    final updatedAt = _date(row['atualizado_em']);
    return ShoppingList(
      id: row['id'] as String,
      name: row['nome'] as String,
      ownerId: row['usuario_id'] as String,
      createdAt: _date(row['criado_em']),
      lastModifiedAt: lastItemChange == null
          ? updatedAt
          : _latest(updatedAt, lastItemChange),
      isCompleted: row['status'] == 'finalizada',
      isFavorite: row['favorita'] as bool? ?? false,
      itemSort: ItemSort.fromCode(row['ordenacao']),
      purchaseLocation: purchase?['local_compra'] as String?,
      // Data sem horário: não converter o fuso, para não mudar o dia
      purchaseDate: purchase == null
          ? null
          : DateTime.parse(purchase['data_compra'] as String),
      totalSpent: purchase == null
          ? null
          : (purchase['valor_total_centavos'] as int) / 100,
    );
  }

  static Category _category(Row row) {
    final hex = (row['cor_hex'] as String? ?? '').replaceFirst('#', '');
    final rgb = hex.length < 6
        ? null
        : int.tryParse(hex.substring(hex.length - 6), radix: 16);
    final colorValue = 0xFF000000 | (rgb ?? 0xE3F2FD);
    return Category(
      id: row['id'] as String,
      name: row['nome'] as String,
      isCollapsed: row['colapsada'] as bool,
      colorValue: colorValue,
      corHex: row['cor_hex'] as String? ?? '#E3F2FD',
      sortOrder: row['ordem'] as int,
      criadoEm: _date(row['criado_em']),
      atualizadoEm: _date(row['atualizado_em']),
    );
  }

  static ShoppingItem _item(Row row, List<Category> categories) {
    final categoryId = row['categoria_id'] as String?;
    final createdAt = _date(row['criado_em']);
    final checked = row['completo'] as bool;
    final unit = row['unidade_compra'] as String;
    return ShoppingItem(
      id: row['id'] as String,
      name: row['nome'] as String,
      isChecked: checked,
      // A categoria pode ter sido excluída entre uma consulta e outra
      categoryId: categories.any((c) => c.id == categoryId) ? categoryId : null,
      createdAt: createdAt,
      checkedAt: checked && row['completo_em'] != null
          ? _date(row['completo_em'])
          : null,
      quantityValue: (row['quantidade_compra'] as num).toDouble(),
      quantityUnit: unit,
      priceValue: (row['preco_base_centavos'] as int? ?? 0) / 100,
      priceUnit: row['unidade_preco'] as String? ?? unit,
      totalValue: (row['valor_total_centavos'] as int) / 100,
      listId: row['lista_id'] as String,
      origem: ItemOrigem.values.byName(row['origem'] as String),
      ordemDb: row['ordem'] as int,
      criadoEm: createdAt,
      atualizadoEm: _date(row['atualizado_em']),
    );
  }
}
