import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/pending_operation.dart';
import '../models/shopping_item.dart';
import '../models/shopping_list.dart';
import '../services/sync_operations.dart';
import 'list_content_copy.dart';
import 'shopping_repository.dart';
import 'sync_queue_repository.dart';

/// Converte os IDs provisórios de versões anteriores (`list-...`) em UUIDs.
///
/// - Listas repetidas ou compartilhadas entre visitante e conta passam a ter
///   conteúdo próprio, sem IDs de itens em comum.
/// - Listas de usuários autenticados que nunca chegaram ao banco são colocadas
///   na fila, com categorias e itens.
///
/// Os novos IDs são derivados dos antigos. Se o app for interrompido no meio,
/// a próxima abertura repete a migração e chega ao mesmo resultado.
class LocalIdMigration {
  static const _doneKey = 'local_ids_migrated';
  static const backupKey = 'backup_before_id_migration';
  static const _namespace = 'b0a1f3c2-6d5e-4f70-8a9b-3c2d1e0f4a5b';
  static const _uuid = Uuid();

  final ShoppingRepository _repository;
  final SyncQueueRepository _queue;

  LocalIdMigration(this._repository, this._queue);

  SharedPreferences get _prefs => _repository.prefs;

  Future<void> run() async {
    await _migrateIds();
    await _assignOperationOwners();
  }

  /// Identifica a conta das operações gravadas antes de a fila guardar o dono.
  ///
  /// Zera as tentativas, que podem ter falhado por usar a conta errada.
  Future<void> _assignOperationOwners() async {
    final operations = await _queue.loadQueue();
    if (operations.every((op) => op.ownerId != null)) return;

    // Dono de cada lista, categoria e item conhecido neste aparelho
    final owners = <String, String>{};
    for (final list in await _repository.loadAllShoppingListsRaw()) {
      final content = await _load(list.id);
      for (final id in [
        list.id,
        ...content.categories.map((c) => c.id),
        ...content.items.map((i) => i.id),
      ]) {
        if (id != semCategoriaId) owners[id] = list.ownerId;
      }
    }

    await _queue.saveQueue([
      for (final op in operations)
        if (op.ownerId != null)
          op
        else
          op.copyWith(
            ownerId:
                op.payload['userId'] as String? ??
                owners[op.payload['listId']] ??
                owners[op.payload['categoryId']] ??
                owners[op.payload['itemId']],
            retryCount: 0,
          ),
    ]);
  }

  Future<void> _migrateIds() async {
    if (_prefs.getBool(_doneKey) ?? false) return;

    final lists = await _repository.loadAllShoppingListsRaw();
    final legacy = lists.where((l) => !Uuid.isValidUUID(fromString: l.id));
    if (legacy.isEmpty) {
      await _prefs.setBool(_doneKey, true);
      return;
    }

    await _backup();

    // As listas que já têm UUID podem estar no banco, então seus IDs têm
    // prioridade e não mudam.
    final usedIds = <String>{};
    for (final list in lists.where((l) => !legacy.contains(l))) {
      final content = await _load(list.id);
      usedIds
        ..addAll(content.categories.map((c) => c.id))
        ..addAll(content.items.map((i) => i.id));
    }

    final newLists = <ShoppingList>[];
    final uploads = <PendingOperation>[];
    final migratedIds = <String, String>{};

    for (final list in lists) {
      if (!legacy.contains(list)) {
        newLists.add(list);
        continue;
      }

      final newList = list.copyWith(id: _derive('${list.ownerId}/${list.id}'));
      String keepOrDerive(String id) =>
          Uuid.isValidUUID(fromString: id) && usedIds.add(id)
          ? id
          : _derive('${newList.id}/$id');

      final content = remapListContent(
        await _load(list.id),
        listId: newList.id,
        categoryId: keepOrDerive,
        itemId: keepOrDerive,
      );
      await _repository.saveCategories(newList.id, content.categories);
      await _repository.saveItems(newList.id, content.items);

      newLists.add(newList);
      migratedIds.putIfAbsent(list.id, () => newList.id);

      // Listas finalizadas dependem do registro de histórico (passo 2.5)
      final isGuest = list.ownerId.isEmpty || list.ownerId.startsWith('guest_');
      if (!isGuest && !list.isCompleted) {
        uploads.addAll(
          uploadListOperations(
            list: newList,
            categories: content.categories,
            items: content.items,
            userId: list.ownerId,
          ).map((op) => op.copyWith(ownerId: list.ownerId)),
        );
      }
    }

    // O envio completo acima substitui o que estava pendente dessas listas
    final pending = (await _queue.loadQueue()).where((op) {
      final listId = op.type == PendingOperationType.createList
          ? op.payload['id'] ?? op.payload['tempId']
          : op.payload['listId'];
      return !migratedIds.containsKey(listId) &&
          !migratedIds.containsValue(listId);
    });
    await _queue.saveQueue([...pending, ...uploads]);

    final activeId = _repository.loadActiveListId();
    if (migratedIds[activeId] case final newId?) {
      await _repository.saveActiveListId(newId);
    }
    await _repository.replaceAllShoppingLists(newLists);
    await _prefs.setBool(_doneKey, true);

    for (final oldId in migratedIds.keys) {
      await _repository.deleteListData(oldId);
    }
  }

  String _derive(String value) => _uuid.v5(_namespace, value);

  Future<ListContent> _load(String listId) async => (
    categories: await _repository.loadCategories(listId),
    items: await _repository.loadItems(listId),
  );

  /// Guarda os dados originais uma única vez.
  Future<void> _backup() async {
    if (_prefs.containsKey(backupKey)) return;
    final data = {
      for (final key in _prefs.getKeys())
        if (key.startsWith('shopping_') ||
            key == 'active_shopping_list_id' ||
            key == 'pending_sync_queue')
          key: _prefs.get(key),
    };
    await _prefs.setString(backupKey, jsonEncode(data));
  }
}
