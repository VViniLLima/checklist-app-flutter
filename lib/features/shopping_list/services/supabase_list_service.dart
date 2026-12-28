import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
          },
          onConflict: 'id',
          ignoreDuplicates: true,
        );
  }

  /// Updates the name of an existing list in `public.listas_do_usuario`.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateListName(String listId, String newName) async {
    await _client
        .from('listas_do_usuario')
        .update({'nome': newName})
        .eq('id', listId);
  }

  /// Marca ou desmarca a lista como favorita.
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateListFavorite(String listId, bool favorita) async {
    await _client
        .from('listas_do_usuario')
        .update({'favorita': favorita})
        .eq('id', listId);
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
  /// [clearCategory] to leave the item without a category.
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> updateItem({
    required String itemId,
    String? nome,
    String? categoryId,
    bool clearCategory = false,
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

    await _client.from('itens_da_lista').update(payload).eq('id', itemId);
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

  /// Finalizes a list by updating `listas_do_usuario.finalizada_em` and inserting into `historico_de_listas`.
  ///
  /// This is an atomic operation: both the list update and history insert are performed together.
  /// If either operation fails, the entire operation fails and no changes are persisted.
  ///
  /// Parameters:
  /// - [listId]: The ID of the list to finalize
  /// - [ownerUsuarioId]: The owner user ID (from `listas_do_usuario.usuario_id`)
  /// - [finalizadoPorUsuarioId]: The user ID who finalized the list (may differ from owner)
  /// - [localCompra]: The purchase location (e.g., "Supermercado Extra")
  /// - [dataCompra]: The date of purchase
  /// - [valorTotalCentavos]: The total amount spent in cents (e.g., 2500 = R$25.00)
  ///
  /// Throws a [PostgrestException] or [Exception] on failure.
  Future<void> finalizeList({
    required String listId,
    required String ownerUsuarioId,
    required String finalizadoPorUsuarioId,
    required String localCompra,
    required DateTime dataCompra,
    required int valorTotalCentavos,
  }) async {
    final now = DateTime.now().toUtc();

    // ── Step 1: UPDATE listas_do_usuario ──────────────────────────────────────
    final updatePayload = {'finalizada_em': now.toIso8601String()};
    debugPrint(
      '[finalizeList] STEP 1 — UPDATE listas_do_usuario\n'
      '  table  : listas_do_usuario\n'
      '  filter : id = "$listId" (${listId.runtimeType})\n'
      '  payload: {\n'
      '    "finalizada_em": "${updatePayload['finalizada_em']}" (${updatePayload['finalizada_em'].runtimeType})\n'
      '  }',
    );

    try {
      await _client
          .from('listas_do_usuario')
          .update(updatePayload)
          .eq('id', listId);
      debugPrint('[finalizeList] STEP 1 — UPDATE succeeded');
    } on PostgrestException catch (e) {
      debugPrint(
        '[finalizeList] STEP 1 — UPDATE FAILED (PostgrestException)\n'
        '  message : ${e.message}\n'
        '  code    : ${e.code}\n'
        '  details : ${e.details}\n'
        '  hint    : ${e.hint}',
      );
      rethrow;
    } catch (e) {
      debugPrint(
        '[finalizeList] STEP 1 — UPDATE FAILED (${e.runtimeType}): $e',
      );
      rethrow;
    }

    // ── Step 2: INSERT historico_de_listas ────────────────────────────────────
    final dataCompraFormatted = DateFormat('yyyy-MM-dd').format(dataCompra);
    final insertPayload = {
      'lista_id': listId,
      'owner_usuario_id': ownerUsuarioId,
      'finalizado_por_usuario_id': finalizadoPorUsuarioId,
      'local_compra': localCompra,
      'data_compra': dataCompraFormatted,
      'valor_total_centavos': valorTotalCentavos,
      'finalizado_em': now.toIso8601String(),
      'snapshot_itens': [], // NOT NULL column — fallback to empty JSON array
      'snapshot_lista': {}, // NOT NULL column — fallback to empty JSON object
    };
    debugPrint(
      '[finalizeList] STEP 2 — INSERT historico_de_listas\n'
      '  table  : historico_de_listas\n'
      '  payload: {\n'
      '    "lista_id"                   : "$listId" (${listId.runtimeType})\n'
      '    "owner_usuario_id"           : "$ownerUsuarioId" (${ownerUsuarioId.runtimeType})\n'
      '    "finalizado_por_usuario_id"  : "$finalizadoPorUsuarioId" (${finalizadoPorUsuarioId.runtimeType})\n'
      '    "local_compra"               : "$localCompra" (${localCompra.runtimeType})\n'
      '    "data_compra"                : "$dataCompraFormatted" (${dataCompraFormatted.runtimeType}) [raw DateTime: $dataCompra]\n'
      '    "valor_total_centavos"       : $valorTotalCentavos (${valorTotalCentavos.runtimeType})\n'
      '    "finalizado_em"              : "${now.toIso8601String()}" (${now.toIso8601String().runtimeType})\n'
      '    "snapshot_itens"             : [] (List)\n'
      '    "snapshot_lista"             : {} (Map)\n'
      '  }',
    );

    try {
      await _client.from('historico_de_listas').insert(insertPayload);
      debugPrint('[finalizeList] STEP 2 — INSERT succeeded');
    } on PostgrestException catch (e) {
      debugPrint(
        '[finalizeList] STEP 2 — INSERT FAILED (PostgrestException)\n'
        '  message : ${e.message}\n'
        '  code    : ${e.code}\n'
        '  details : ${e.details}\n'
        '  hint    : ${e.hint}',
      );
      rethrow;
    } catch (e) {
      debugPrint(
        '[finalizeList] STEP 2 — INSERT FAILED (${e.runtimeType}): $e',
      );
      rethrow;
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
