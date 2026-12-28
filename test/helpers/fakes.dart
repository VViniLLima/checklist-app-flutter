import 'dart:async';

import 'package:checklist_app/features/shopping_list/services/supabase_list_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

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

  FakeDatabase(this.connectivity);

  List<Map<String, Object?>> itemsOf(String listId) =>
      items.values.where((i) => i['lista_id'] == listId).toList();

  void _require(bool condition, String message) {
    if (!condition) throw Exception(message);
  }

  @override
  Future<void> insertList({
    required String id,
    required String userId,
    required String name,
    String? descricao,
    String moeda = 'BRL',
    String origem = 'manual',
  }) async {
    _require(connectivity.online, 'sem conexão');
    _require(userId == currentUserId, 'violates row-level security policy');
    lists.putIfAbsent(
      id,
      () => {'usuario_id': userId, 'nome': name, 'origem': origem},
    );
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
    _require(connectivity.online, 'sem conexão');
    _require(lists.containsKey(listId), 'lista inexistente');
    _require(
      lists[listId]!['usuario_id'] == currentUserId,
      'violates row-level security policy',
    );
    categories.putIfAbsent(
      id,
      () => {'lista_id': listId, 'nome': name, 'cor_hex': corHex},
    );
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
    required int totalCentavos,
    required bool completo,
    required String origem,
    required int ordem,
    DateTime? completoEm,
    String? descricao,
    String? refeicaoOrigemResumo,
  }) async {
    _require(connectivity.online, 'sem conexão');
    _require(lists.containsKey(listId), 'lista inexistente');
    _require(
      lists[listId]!['usuario_id'] == currentUserId,
      'violates row-level security policy',
    );
    _require(quantidadeCompra > 0, 'quantidade inválida');
    _require(
      categoryId == null || categories[categoryId]?['lista_id'] == listId,
      'categoria de outra lista',
    );
    items.putIfAbsent(
      id,
      () => {'lista_id': listId, 'categoria_id': categoryId, 'nome': nome},
    );
  }

  @override
  Future<void> updateItem({
    required String itemId,
    String? nome,
    String? categoryId,
    double? quantidadeCompra,
    String? unidadeCompra,
    int? precoCentavos,
    String? unidadePreco,
    int? totalCentavos,
    bool? completo,
    DateTime? completoEm,
    String? origem,
    int? ordem,
    String? descricao,
  }) async {
    _require(connectivity.online, 'sem conexão');
    if (nome != null) items[itemId]?['nome'] = nome;
  }

  @override
  Future<void> softDeleteItem(String itemId) async {
    _require(connectivity.online, 'sem conexão');
    items[itemId]?['removido'] = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
