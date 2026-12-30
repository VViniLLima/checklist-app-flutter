import 'dart:async';

import 'package:checklist_app/features/shopping_list/data/cloud_account.dart';
import 'package:checklist_app/features/shopping_list/services/supabase_list_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Conectividade controlada pelo teste. Começa offline.
class FakeConnectivity implements Connectivity {
  final _changes = StreamController<List<ConnectivityResult>>.broadcast();
  bool online = false;

  List<ConnectivityResult> get _result => [
    online ? ConnectivityResult.wifi : ConnectivityResult.none,
  ];

  void reconnect() {
    online = true;
    _changes.add(_result);
  }

  void close() => _changes.close();

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => _result;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _changes.stream;
}

/// Banco em memória com as regras do Supabase que afetam a sincronização:
/// lista e categoria precisam existir antes, e IDs repetidos são ignorados.
class FakeDatabase implements SupabaseListService {
  final FakeConnectivity connectivity;

  /// Conta conectada. Como na RLS, só ela pode gravar nas próprias listas.
  String? currentUserId;

  final lists = <String, Map<String, Object?>>{};
  final categories = <String, Map<String, Object?>>{};
  final items = <String, Map<String, Object?>>{};

  final history = <String, Map<String, Object?>>{};

  FakeDatabase(this.connectivity);

  List<Map<String, Object?>> itemsOf(String listId) =>
      items.values.where((i) => i['lista_id'] == listId).toList();

  /// Nomes que o banco recusa, para simular uma restrição.
  final refusedNames = <String>{};

  /// Quantas gravações foram tentadas.
  int requests = 0;

  /// Permite simular falhas: recebe o número da tentativa, a partir de 1.
  void Function(int request)? onRequest;

  /// Simula uma resposta perdida: a gravação ocorre, mas o app não fica sabendo.
  bool loseNextResponse = false;

  /// Como o gatilho calculate_item_total: ignora o total enviado pelo app.
  Map<String, Object?> _withTotal(Map<String, Object?> item) {
    item['total'] =
        ((item['quantidade'] as double) *
                (item['fator'] as double) *
                (item['preco'] as int))
            .round();
    return item;
  }

  /// Como o gatilho ensure_parent_list_not_finalized.
  void _requireOpen(Object? listId) => _require(
    lists[listId]?['status'] != 'finalizada',
    'lista finalizada',
    'P0001',
  );

  /// Data de criação e alteração definida pelo banco, sempre crescente.
  Map<String, Object?> _created(Map<String, Object?> row) {
    final now = _now();
    return row..addAll({'criado_em': now, 'atualizado_em': now});
  }

  DateTime _clock = DateTime.now().toUtc();
  String _now() =>
      (_clock = _clock.add(const Duration(milliseconds: 1))).toIso8601String();

  /// Executado durante a leitura, para simular alterações simultâneas.
  Future<void> Function()? onFetch;
  int fetches = 0;

  @override
  Future<CloudAccount> fetchAccount({bool includeRemoved = false}) async {
    if (!connectivity.online) throw Exception('sem conexão');
    fetches++;
    bool isMine(Object? listId) =>
        lists[listId]?['usuario_id'] == currentUserId;
    List<Row> rows(
      Map<String, Map<String, Object?>> table,
      Object? Function(String id, Map<String, Object?> row) listId,
    ) => [
      for (final MapEntry(key: id, value: row) in table.entries)
        if (isMine(listId(id, row))) {...row, 'id': id},
    ];

    final account = CloudAccount.fromRows(
      lists: rows(lists, (id, _) => id),
      categories: rows(categories, (_, row) => row['lista_id']),
      items: [
        for (final row in rows(items, (_, row) => row['lista_id']))
          if (includeRemoved || row['removido'] != true)
            {
              ...row,
              'removido_em': row['removido'] == true ? _now() : null,
              'quantidade_compra': row['quantidade'],
              'unidade_compra': row['unidade'],
              'preco_base_centavos': row['preco'],
              'valor_total_centavos': row['total'],
            },
      ],
      history: [
        for (final MapEntry(key: listId, value: row) in history.entries)
          if (isMine(listId))
            {
              'lista_id': listId,
              'local_compra': row['local'],
              'data_compra': (row['data']! as DateTime)
                  .toIso8601String()
                  .substring(0, 10),
              'valor_total_centavos': row['valor'],
            },
      ],
    );
    await onFetch?.call();
    return account;
  }

  void _begin() {
    requests++;
    if (!connectivity.online) throw Exception('sem conexão');
    onRequest?.call(requests);
  }

  void _end() {
    if (!loseNextResponse) return;
    loseNextResponse = false;
    throw TimeoutException('resposta perdida');
  }

  void _require(bool condition, String message, [String code = '23503']) {
    if (!condition) throw PostgrestException(message: message, code: code);
  }

  @override
  Future<void> insertList({
    required String id,
    required String userId,
    required String name,
    String? descricao,
    String moeda = 'BRL',
    String origem = 'manual',
    bool favorita = false,
    String? ordenacao,
  }) async {
    _begin();
    _require(!refusedNames.contains(name), 'recusado', '23514');
    _require(
      userId == currentUserId,
      'violates row-level security policy',
      '42501',
    );
    lists.putIfAbsent(
      id,
      () => _created({
        'usuario_id': userId,
        'nome': name,
        'origem': origem,
        'favorita': favorita,
        'ordenacao': ordenacao ?? 'mais_antigos',
        'status': 'ativa',
      }),
    );
    _end();
  }

  @override
  Future<void> insertCategory({
    required String id,
    required String listId,
    required String name,
    required String corHex,
    required int ordem,
    bool colapsada = false,
  }) async {
    _begin();
    _require(!refusedNames.contains(name), 'recusado', '23514');
    _requireOpen(listId);
    // A RLS é verificada antes da chave estrangeira: para uma lista que não
    // existe mais, o erro também é de permissão
    _require(
      lists[listId]?['usuario_id'] == currentUserId,
      'violates row-level security policy',
      '42501',
    );
    _require(
      !categories.entries.any(
        (c) =>
            c.key != id &&
            c.value['lista_id'] == listId &&
            c.value['nome'] == name,
      ),
      'nome de categoria repetido',
      '23505',
    );
    categories.putIfAbsent(
      id,
      () => _created({
        'lista_id': listId,
        'nome': name,
        'cor_hex': corHex,
        'ordem': ordem,
        'colapsada': colapsada,
      }),
    );
    _end();
  }

  @override
  Future<void> insertItem({
    required String id,
    required String listId,
    required String? categoryId,
    required String nome,
    required double quantidadeCompra,
    required String unidadeCompra,
    required int precoCentavos,
    required String unidadePreco,
    required double fatorConversao,
    required int totalCentavos,
    required bool completo,
    required String origem,
    required int ordem,
    DateTime? completoEm,
    String? descricao,
    String? refeicaoOrigemResumo,
  }) async {
    _begin();
    _require(!refusedNames.contains(nome), 'recusado', '23514');
    _requireOpen(listId);
    // A RLS é verificada antes da chave estrangeira: para uma lista que não
    // existe mais, o erro também é de permissão
    _require(
      lists[listId]?['usuario_id'] == currentUserId,
      'violates row-level security policy',
      '42501',
    );
    _require(quantidadeCompra > 0, 'quantidade inválida', '23514');
    _require(
      categoryId == null || categories[categoryId]?['lista_id'] == listId,
      'categoria de outra lista',
    );
    items.putIfAbsent(
      id,
      () => _created(
        _withTotal({
          'lista_id': listId,
          'categoria_id': categoryId,
          'nome': nome,
          'completo': completo,
          'completo_em': completoEm?.toIso8601String(),
          'quantidade': quantidadeCompra,
          'unidade': unidadeCompra,
          'preco': precoCentavos,
          'unidade_preco': unidadePreco,
          'fator': fatorConversao,
          'origem': origem,
          'ordem': ordem,
        }),
      ),
    );
    _end();
  }

  @override
  Future<void> updateItem({
    required String itemId,
    String? nome,
    String? categoryId,
    bool clearCategory = false,
    bool restore = false,
    double? quantidadeCompra,
    String? unidadeCompra,
    int? precoCentavos,
    String? unidadePreco,
    double? fatorConversao,
    int? totalCentavos,
    bool? completo,
    DateTime? completoEm,
    String? origem,
    int? ordem,
    String? descricao,
  }) async {
    _begin();
    final item = items[itemId];
    _require(item != null, 'registro inexistente');
    if (item != null) {
      _requireOpen(item['lista_id']);
      _require(
        categoryId == null || categories.containsKey(categoryId),
        'categoria inexistente',
      );
      item.addAll({
        'nome': ?nome,
        'completo': ?completo,
        'completo_em': completoEm?.toIso8601String(),
        'unidade': ?unidadeCompra,
        'unidade_preco': ?unidadePreco,
        'origem': ?origem,
        'ordem': ?ordem,
        if (restore) 'removido': false,
        'atualizado_em': _now(),
        'quantidade': ?quantidadeCompra,
        'preco': ?precoCentavos,
        'fator': ?fatorConversao,
        if (categoryId != null || clearCategory) 'categoria_id': categoryId,
      });
      _withTotal(item);
    }
    _end();
  }

  @override
  Future<void> softDeleteItem(String itemId) async {
    _begin();
    items[itemId]?['removido'] = true;
  }

  @override
  Future<void> updateCategoryName(String categoryId, String newName) async {
    _begin();
    categories[categoryId]?['nome'] = newName;
    _end();
  }

  @override
  Future<void> deleteCategory(String categoryId) async {
    _begin();
    categories.remove(categoryId);
    // ON DELETE SET NULL (migração 005)
    for (final item in items.values) {
      if (item['categoria_id'] == categoryId) item['categoria_id'] = null;
    }
    _end();
  }

  @override
  Future<void> finalizeList({
    required String listId,
    required String localCompra,
    required DateTime dataCompra,
    required int valorTotalCentavos,
    required DateTime finalizadoEm,
  }) async {
    _begin();
    _require(lists.containsKey(listId), 'lista inexistente', 'P0001');
    history.putIfAbsent(
      listId,
      () => {
        'local': localCompra,
        'data': dataCompra,
        'valor': valorTotalCentavos,
        'itens': [
          for (final item in itemsOf(listId))
            if (item['removido'] != true) item['nome'],
        ],
      },
    );
    lists[listId]!['status'] = 'finalizada';
    _end();
  }

  @override
  Future<Set<String>> findFinalizedLists(List<String> listIds) async {
    if (!connectivity.online) throw Exception('sem conexão');
    return history.keys.where(listIds.contains).toSet();
  }

  @override
  Future<void> updateCategoryColor(String categoryId, String corHex) async {
    _begin();
    categories[categoryId]?['cor_hex'] = corHex;
    _end();
  }

  @override
  Future<void> updateCategoryCollapsed(
    String categoryId,
    bool colapsada,
  ) async {
    _begin();
    categories[categoryId]?['colapsada'] = colapsada;
    _end();
  }

  @override
  Future<void> updateCategoryOrder(String categoryId, int ordem) async {
    _begin();
    categories[categoryId]?['ordem'] = ordem;
    _end();
  }

  @override
  Future<void> updateListFavorite(String listId, bool favorita) async {
    _begin();
    _require(lists.containsKey(listId), 'registro inexistente');
    lists[listId]!['favorita'] = favorita;
    _end();
  }

  @override
  Future<void> updateListSort(String listId, String ordenacao) async {
    _begin();
    _require(lists.containsKey(listId), 'registro inexistente');
    lists[listId]!['ordenacao'] = ordenacao;
    _end();
  }

  @override
  Future<void> updateListName(String listId, String newName) async {
    _begin();
    _require(lists.containsKey(listId), 'registro inexistente');
    lists[listId]!['nome'] = newName;
    _end();
  }

  @override
  Future<void> deleteList(String listId) async {
    _begin();
    lists.remove(listId);
    items.removeWhere((_, item) => item['lista_id'] == listId);
    _end();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
