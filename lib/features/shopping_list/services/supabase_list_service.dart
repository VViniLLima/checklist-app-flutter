import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/cloud_account.dart';
import '../models/item_sort.dart';

/// Service responsible for persisting shopping lists in the Supabase database.
///
/// Handles the `public.listas_do_usuario` table for authenticated users.
/// Guest users are not supported — callers must check authentication first.
class SupabaseListService {
  final SupabaseClient _client;

  SupabaseListService({SupabaseClient? client})
    : _client = client ?? Supabase.instance.client;

  // Os IDs são criados no aparelho. As inserções ignoram um ID já existente,
  // para que repetir um envio não duplique nem sobrescreva registros.

  /// Inserts a list into `public.listas_do_usuario`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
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
    await _client
        .from('listas_do_usuario')
        .upsert(
          {
            'id': id,
            'usuario_id': userId,
            'plano_alimentar_id': null,
            'llm_geracao_id': null,
            'nome': name,
            'descricao': descricao,
            'origem': origem,
            'status': 'ativa',
            'moeda': moeda,
            'finalizada_em': null,
            if (favorita) 'favorita': true,
            if (ordenacao != null && ordenacao != ItemSort.oldest.code)
              'ordenacao': ordenacao,
          },
          onConflict: 'id',
          ignoreDuplicates: true,
        );
  }

  /// Updates the name of an existing list in `public.listas_do_usuario`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateListName(String listId, String newName) async {
    _requireRow(
      await _client
          .from('listas_do_usuario')
          .update({'nome': newName})
          .eq('id', listId)
          .select('id'),
    );
  }

  /// O banco não considera erro alterar um registro que não existe mais. Sem
  /// isto, a alteração se perderia sem que o usuário soubesse.
  static void _requireRow(List<Map<String, dynamic>> rows) {
    if (rows.isNotEmpty) return;
    throw const PostgrestException(
      message: 'registro inexistente',
      code: '23503',
    );
  }

  /// Guarda a ordem escolhida para os itens da lista.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateListSort(String listId, String ordenacao) async {
    _requireRow(
      await _client
          .from('listas_do_usuario')
          .update({'ordenacao': ordenacao})
          .eq('id', listId)
          .select('id'),
    );
  }

  /// Marca ou desmarca a lista como favorita.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateListFavorite(String listId, bool favorita) async {
    _requireRow(
      await _client
          .from('listas_do_usuario')
          .update({'favorita': favorita})
          .eq('id', listId)
          .select('id'),
    );
  }

  /// Deletes a list from `public.listas_do_usuario`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> deleteList(String listId) async {
    await _client.from('listas_do_usuario').delete().eq('id', listId);
  }

  /// Inserts a category into `public.categorias_da_lista`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> insertCategory({
    required String id,
    required String listId,
    required String name,
    required String corHex,
    required int ordem,
    bool colapsada = false,
  }) async {
    final now = DateTime.now().toUtc();
    await _client
        .from('categorias_da_lista')
        .upsert(
          {
            'id': id,
            'lista_id': listId,
            'nome': name,
            'cor_hex': corHex,
            'ordem': ordem,
            'colapsada': colapsada,
            'criado_em': now.toIso8601String(),
            'atualizado_em': now.toIso8601String(),
          },
          onConflict: 'id',
          ignoreDuplicates: true,
        );
  }

  /// Updates a category's name in `public.categorias_da_lista`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateCategoryName(String categoryId, String newName) async {
    final now = DateTime.now().toUtc();
    await _client
        .from('categorias_da_lista')
        .update({'nome': newName, 'atualizado_em': now.toIso8601String()})
        .eq('id', categoryId);
  }

  /// Updates a category's color in `public.categorias_da_lista`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateCategoryColor(String categoryId, String corHex) async {
    final now = DateTime.now().toUtc();
    await _client
        .from('categorias_da_lista')
        .update({'cor_hex': corHex, 'atualizado_em': now.toIso8601String()})
        .eq('id', categoryId);
  }

  /// Deletes a category from `public.categorias_da_lista`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> deleteCategory(String categoryId) async {
    await _client.from('categorias_da_lista').delete().eq('id', categoryId);
  }

  /// Updates a category's collapsed state in `public.categorias_da_lista`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateCategoryCollapsed(
    String categoryId,
    bool colapsada,
  ) async {
    final now = DateTime.now().toUtc();
    await _client
        .from('categorias_da_lista')
        .update({
          'colapsada': colapsada,
          'atualizado_em': now.toIso8601String(),
        })
        .eq('id', categoryId);
  }

  /// Updates a category's order in `public.categorias_da_lista`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateCategoryOrder(String categoryId, int ordem) async {
    final now = DateTime.now().toUtc();
    await _client
        .from('categorias_da_lista')
        .update({'ordem': ordem, 'atualizado_em': now.toIso8601String()})
        .eq('id', categoryId);
  }
  // ==================== Items ====================

  /// Inserts an item into `public.itens_da_lista`.
  ///
  /// [precoCentavos] is the unit price in cents (e.g. 250 = R$2.50).
  /// [totalCentavos] is the total value in cents.
  /// [categoryId] can be null - if so, the database trigger will automatically
  /// assign a 'sem-categoria' category for the list via the get_or_create_sem_categoria function.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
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
    final now = DateTime.now().toUtc();
    await _client
        .from('itens_da_lista')
        .upsert(
          {
            'id': id,
            'lista_id': listId,
            'categoria_id': categoryId,
            'nome': nome,
            'descricao': descricao,
            'quantidade_compra': quantidadeCompra,
            'unidade_compra': unidadeCompra,
            'preco_base_centavos': precoCentavos,
            'unidade_preco': unidadePreco,
            'fator_conversao': fatorConversao,
            'valor_total_centavos': totalCentavos,
            'completo': completo,
            'completo_em': completoEm?.toUtc().toIso8601String(),
            'origem': origem,
            'refeicao_origem_resumo': refeicaoOrigemResumo,
            'ordem': ordem,
            'criado_em': now.toIso8601String(),
            'atualizado_em': now.toIso8601String(),
            'removido_em': null,
          },
          onConflict: 'id',
          ignoreDuplicates: true,
        );
  }

  /// Updates mutable fields of an item in `public.itens_da_lista`.
  ///
  /// Only non-null parameters are included in the update payload. Use
  /// [clearCategory] to leave the item without a category and [restore] to undo
  /// its removal.
  /// Throws a [PostgrestException] or [Exception] on failure.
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
    final now = DateTime.now().toUtc();
    final payload = <String, dynamic>{'atualizado_em': now.toIso8601String()};

    if (restore) payload['removido_em'] = null;
    if (nome != null) payload['nome'] = nome;
    if (categoryId != null || clearCategory) {
      payload['categoria_id'] = categoryId;
    }
    if (quantidadeCompra != null) {
      payload['quantidade_compra'] = quantidadeCompra;
    }
    if (unidadeCompra != null) payload['unidade_compra'] = unidadeCompra;
    if (precoCentavos != null) {
      payload['preco_base_centavos'] = precoCentavos;
    }
    if (unidadePreco != null) payload['unidade_preco'] = unidadePreco;
    if (fatorConversao != null) payload['fator_conversao'] = fatorConversao;
    if (totalCentavos != null) {
      payload['valor_total_centavos'] = totalCentavos;
    }
    if (completo != null) payload['completo'] = completo;
    if (completoEm != null) {
      payload['completo_em'] = completoEm.toUtc().toIso8601String();
    }
    if (origem != null) payload['origem'] = origem;
    if (ordem != null) payload['ordem'] = ordem;
    if (descricao != null) payload['descricao'] = descricao;

    _requireRow(
      await _client
          .from('itens_da_lista')
          .update(payload)
          .eq('id', itemId)
          .select('id'),
    );
  }

  /// Soft-deletes an item by setting `removido_em` in `public.itens_da_lista`.
  ///
  /// The row is kept in the DB for audit/history purposes.
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> softDeleteItem(String itemId) async {
    final now = DateTime.now().toUtc();
    await _client
        .from('itens_da_lista')
        .update({
          'removido_em': now.toIso8601String(),
          'atualizado_em': now.toIso8601String(),
        })
        .eq('id', itemId);
  }

  /// Registra a compra no histórico e marca a lista como finalizada, em uma
  /// única transação. Repetir a chamada não duplica o registro.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> finalizeList({
    required String listId,
    required String localCompra,
    required DateTime dataCompra,
    required int valorTotalCentavos,
    required DateTime finalizadoEm,
  }) async {
    await _client.rpc(
      'finalizar_lista',
      params: {
        'p_lista_id': listId,
        'p_local_compra': localCompra,
        'p_data_compra': DateFormat('yyyy-MM-dd').format(dataCompra),
        'p_valor_total_centavos': valorTotalCentavos,
        'p_finalizado_em': finalizadoEm.toUtc().toIso8601String(),
      },
    );
  }

  /// Quais das listas [listIds] já estão no histórico.
  Future<Set<String>> findFinalizedLists(List<String> listIds) async {
    final rows = await _client
        .from('historico_de_listas')
        .select('lista_id')
        .inFilter('lista_id', listIds);
    return {for (final row in rows) row['lista_id'] as String};
  }

  /// Lê todas as listas da conta conectada, com categorias, itens e compras.
  ///
  /// Use [includeRemoved] para saber também quais itens foram removidos.
  Future<CloudAccount> fetchAccount({bool includeRemoved = false}) async {
    final (lists, categories, items, history) = await (
      _fetchAll(
        'listas_do_usuario',
        (query) => query.neq('status', 'arquivada'),
        orderBy: 'criado_em',
      ),
      _fetchAll('categorias_da_lista', (query) => query),
      _fetchAll(
        'itens_da_lista',
        (query) => includeRemoved ? query : query.isFilter('removido_em', null),
      ),
      _fetchAll(
        'historico_de_listas',
        (query) => query,
        columns:
            'id, lista_id, local_compra, data_compra, valor_total_centavos',
      ),
    ).wait;
    return CloudAccount.fromRows(
      lists: lists,
      categories: categories,
      items: items,
      history: history,
    );
  }

  /// Lê todas as linhas, em páginas: o servidor limita as linhas por resposta.
  Future<List<Row>> _fetchAll(
    String table,
    PostgrestFilterBuilder<PostgrestList> Function(
      PostgrestFilterBuilder<PostgrestList> query,
    )
    filter, {
    String columns = '*',
    String orderBy = 'id',
  }) async {
    const pageSize = 1000;
    final rows = <Row>[];
    while (true) {
      final page = await filter(_client.from(table).select(columns))
          .order(orderBy, ascending: true)
          .order('id', ascending: true)
          .range(rows.length, rows.length + pageSize - 1);
      if (page.isEmpty) return rows;
      rows.addAll(page);
    }
  }

  /// Gets the sem-categoria category ID for a specific list.
  /// Returns null if it doesn't exist yet (it will be created automatically by the database trigger).
  Future<String?> getSemCategoriaCategoryId(String listId) async {
    try {
      final response = await _client
          .from('categorias_da_lista')
          .select('id')
          .eq('lista_id', listId)
          .eq('nome', 'Sem categoria')
          .maybeSingle();

      return response?['id'] as String?;
    } catch (e) {
      debugPrint('Error getting sem-categoria category ID: $e');
      return null;
    }
  }
}
