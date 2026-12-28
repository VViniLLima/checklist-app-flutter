import 'dart:async';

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
      () => {'usuario_id': userId, 'nome': name, 'origem': origem},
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
    _require(lists.containsKey(listId), 'lista inexistente');
    _require(
      lists[listId]!['usuario_id'] == currentUserId,
      'violates row-level security policy',
      '42501',
    );
    categories.putIfAbsent(
      id,
      () => {'lista_id': listId, 'nome': name, 'cor_hex': corHex},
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
    _require(lists.containsKey(listId), 'lista inexistente');
    _require(
      lists[listId]!['usuario_id'] == currentUserId,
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
      () => {'lista_id': listId, 'categoria_id': categoryId, 'nome': nome},
    );
    _end();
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
    _begin();
    if (nome != null) items[itemId]?['nome'] = nome;
    if (completo != null) items[itemId]?['completo'] = completo;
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
    _end();
  }

  @override
  Future<void> updateListName(String listId, String newName) async {
    _begin();
    lists[listId]?['nome'] = newName;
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
