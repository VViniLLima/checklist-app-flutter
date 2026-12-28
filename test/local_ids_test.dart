import 'dart:convert';

import 'package:checklist_app/core/services/sync_service.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/shopping_list/data/local_id_migration.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/models/category.dart';
import 'package:checklist_app/features/shopping_list/models/pending_operation.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_item.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_list.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'helpers/fakes.dart';

const userId = '11111111-1111-4111-8111-111111111111';

void main() {
  late ShoppingRepository repository;
  late SyncQueueRepository queue;
  late FakeConnectivity connectivity;
  late FakeDatabase database;
  late SyncService sync;
  late ShoppingListController controller;

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 50));

  Future<void> openApp({String? user = userId}) async {
    repository = await ShoppingRepository.create();
    queue = await SyncQueueRepository.create();
    await LocalIdMigration(repository, queue).run();

    connectivity = FakeConnectivity();
    database = FakeDatabase(connectivity)..currentUserId = user;
    sync = SyncService(
      queueRepo: queue,
      supabaseService: database,
      connectivity: connectivity,
    );
    await sync.initialize();

    final identity = UserIdentityService();
    await identity.initialize();
    identity.updateAuthenticatedUserId(user);
    controller = ShoppingListController(repository, identity)
      ..setSupabaseContext(database, user)
      ..setSyncService(sync);
    await controller.initialize();
  }

  Future<void> reconnect() async {
    connectivity.reconnect();
    await settle();
  }

  group('IDs criados no aparelho', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test(
      'Lista criada offline chega completa e continua no aparelho',
      () async {
        await openApp();
        final list = await controller.addShoppingList('Feira');
        await controller.setActiveList(list.id);
        final category = await controller.addCategory('Frutas');
        await controller.addItem('Banana', category.id);
        await controller.addItem('Sal', null);
        await controller.editItem(controller.allItems.first.id, name: 'Maçã');
        expect(database.lists, isEmpty);

        await reconnect();

        expect(database.lists[list.id]?['nome'], 'Feira');
        expect(database.categories[category.id]?['lista_id'], list.id);
        expect(database.itemsOf(list.id).map((i) => i['nome']), [
          'Maçã',
          'Sal',
        ]);
        expect(await queue.loadQueue(), isEmpty);

        await controller.reloadForOwner();
        expect(controller.activeList?.id, list.id);
        expect(controller.allItems.map((i) => i.name), ['Maçã', 'Sal']);
        expect(database.items.keys, controller.allItems.map((i) => i.id));
      },
    );

    test('Repetir o mesmo envio não duplica registros', () async {
      await openApp();
      final list = await controller.addShoppingList('Feira');
      final operations = await queue.loadQueue();
      await reconnect();
      await sync.enqueueAll(operations);
      await settle();

      expect(database.lists.keys, [list.id]);
    });

    test('Cópia tem IDs próprios e não altera a original', () async {
      await openApp();
      final list = await controller.addShoppingList('Feira');
      await controller.setActiveList(list.id);
      final category = await controller.addCategory('Frutas');
      await controller.addItem('Banana', category.id);
      await reconnect();

      await controller.duplicateShoppingList(list.id);
      await settle();
      final copy = controller.shoppingLists.last;
      await controller.setActiveList(copy.id);
      expect(controller.categories.single.name, 'Frutas');
      expect(
        controller.getItemsByCategory(controller.categories.single.id),
        hasLength(1),
      );
      await controller.editItem(controller.allItems.single.id, name: 'Uva');
      await settle();

      expect(database.lists[copy.id]?['origem'], 'duplicada');
      expect(database.itemsOf(copy.id).single['nome'], 'Uva');
      expect(database.itemsOf(list.id).single['nome'], 'Banana');
      expect((await repository.loadItems(list.id)).single.name, 'Banana');
    });

    test('Item restaurado volta a existir na nuvem', () async {
      await openApp();
      connectivity.online = true;
      final list = await controller.addShoppingList('Feira');
      await controller.setActiveList(list.id);
      await controller.addItem('Banana', null);
      final item = controller.allItems.single;

      await controller.removeItem(item.id);
      await controller.restoreItem(item);
      await settle();

      final restored = controller.allItems.single;
      expect(database.items[item.id]?['removido'], true);
      expect(database.items[restored.id]?['removido'], isNull);
      expect(database.items, contains(restored.id));
    });

    test('Usuário autenticado não recebe lista padrão', () async {
      await openApp();
      expect(controller.shoppingLists, isEmpty);
    });

    test('Operações simultâneas na fila não se perdem', () async {
      await openApp();
      PendingOperation op(int i) => PendingOperation(
        id: 'op-$i',
        type: PendingOperationType.deleteItem,
        payload: const {},
        timestamp: DateTime(2026),
      );
      await queue.enqueue(op(0));
      await Future.wait([
        queue.enqueue(op(1)),
        queue.remove('op-0'),
        queue.enqueue(op(2)),
      ]);
      expect((await queue.loadQueue()).map((o) => o.id), ['op-1', 'op-2']);
    });
  });

  group('Mais de uma conta no aparelho', () {
    const otherUser = '99999999-9999-4999-8999-999999999999';

    ShoppingList oldList(String id, String owner) => ShoppingList(
      id: id,
      name: 'Lista de $owner',
      ownerId: owner,
      createdAt: DateTime(2026),
      lastModifiedAt: DateTime(2026),
    );

    setUp(() {
      SharedPreferences.setMockInitialValues({
        'shopping_lists': jsonEncode([oldList('list-9', otherUser).toJson()]),
        'shopping_items_list-9': jsonEncode([
          ShoppingItem.create(id: '1', name: 'Café').toJson(),
        ]),
      });
    });

    Future<String> createOffline() async {
      final list = await controller.addShoppingList('Feira');
      await controller.setActiveList(list.id);
      await controller.addItem('Banana', null);
      return list.id;
    }

    test('Pendência de outra conta não trava o envio da atual', () async {
      await openApp();
      final listId = await createOffline();

      await reconnect();

      expect(database.lists.keys, [listId]);
      expect(database.itemsOf(listId), hasLength(1));
      expect(sync.pendingCount, 0);
      expect(sync.status, SyncStatusState.idle);

      // Os dados da outra conta esperam o login dela
      database.currentUserId = otherUser;
      controller.setSupabaseContext(database, otherUser);
      await settle();
      expect(
        database.lists.values.map((l) => l['usuario_id']),
        contains(otherUser),
      );
      expect(database.items.values.map((i) => i['nome']), contains('Café'));
      expect(await queue.loadQueue(), isEmpty);
    });

    test(
      'Identifica o dono de operações gravadas sem essa informação',
      () async {
        await openApp();
        final listId = await createOffline();
        // Como a versão anterior gravava, já com uma falha registrada
        final prefs = await SharedPreferences.getInstance();
        final raw = (jsonDecode(prefs.getString('pending_sync_queue')!) as List)
            .cast<Map<String, dynamic>>()
            .map((op) => {...op, 'retryCount': 1}..remove('ownerId'))
            .toList();
        await prefs.setString('pending_sync_queue', jsonEncode(raw));

        await openApp();
        await reconnect();

        expect(database.lists.keys, [listId]);
        expect(database.itemsOf(listId), hasLength(1));
        expect((await queue.loadQueue()).map((o) => o.ownerId).toSet(), {
          otherUser,
        });
      },
    );

    test('Sem login, a fila espera', () async {
      await openApp();
      await createOffline();
      controller.setSupabaseContext(database, null);
      await reconnect();

      expect(database.lists, isEmpty);
      expect((await queue.loadQueue()).every((o) => o.retryCount == 0), true);
    });
  });

  group('Migração de IDs antigos', () {
    const sharedItem = '22222222-2222-4222-8222-222222222222';
    const sharedCategory = '33333333-3333-4333-8333-333333333333';

    ShoppingList list(String id, String owner, {bool completed = false}) =>
        ShoppingList(
          id: id,
          name: '$id de $owner',
          ownerId: owner,
          createdAt: DateTime(2026),
          lastModifiedAt: DateTime(2026),
          isCompleted: completed,
        );

    String categories() => jsonEncode([
      Category(id: semCategoriaId, name: 'Sem categoria').toJson(),
      Category(id: sharedCategory, name: 'Frutas', sortOrder: 1).toJson(),
    ]);
    String items(String listId) => jsonEncode([
      ShoppingItem.create(
        id: sharedItem,
        name: 'Banana',
        categoryId: sharedCategory,
        listId: listId,
      ).toJson(),
      ShoppingItem.create(id: '1700000000', name: 'Sal').toJson(),
    ]);
    String op(String id, PendingOperationType type, Map<String, dynamic> p) =>
        jsonEncode(
          PendingOperation(
            id: id,
            type: type,
            payload: p,
            timestamp: DateTime(2026),
          ).toJson(),
        );

    setUp(() {
      SharedPreferences.setMockInitialValues({
        'guest_owner_id': 'guest_a',
        'active_shopping_list_id': 'list-1',
        'shopping_lists': jsonEncode([
          list('list-1', userId).toJson(),
          list('list-1', 'guest_a').toJson(),
          list('list-2', userId).toJson(),
          list('list-3', userId, completed: true).toJson(),
        ]),
        'shopping_categories_list-1': categories(),
        'shopping_items_list-1': items('list-1'),
        'shopping_categories_list-2': categories(),
        'shopping_items_list-2': items('list-1'),
        'pending_sync_queue':
            '[${op('a', PendingOperationType.createList, {'userId': userId, 'name': 'x', 'tempId': 'list-1'})},'
            '${op('b', PendingOperationType.createCategory, {'listId': 'list-1', 'name': 'Frutas', 'corHex': '#E3F2FD', 'ordem': 1, 'tempId': sharedCategory})},'
            '${op('c', PendingOperationType.deleteItem, {'itemId': sharedItem})}]',
      });
    });

    test('Preserva conteúdo, separa listas e envia o que faltava', () async {
      await openApp();

      final all = await repository.loadAllShoppingListsRaw();
      expect(all, hasLength(4));
      expect(all.map((l) => l.id).toSet(), hasLength(4));
      expect(all.every((l) => Uuid.isValidUUID(fromString: l.id)), true);

      final itemIds = <String>{};
      for (final l in all.where((l) => !l.isCompleted)) {
        final its = await repository.loadItems(l.id);
        final cats = await repository.loadCategories(l.id);
        expect(its.map((i) => i.name), ['Banana', 'Sal']);
        expect(cats.map((c) => c.name), ['Sem categoria', 'Frutas']);
        expect(cats.first.id, semCategoriaId);
        expect(its.first.categoryId, cats.last.id);
        expect(its.every((i) => i.listId == l.id), true);
        itemIds.addAll(its.map((i) => i.id));
      }
      expect(itemIds, hasLength(6));
      expect(controller.allItems, hasLength(2));
      expect((await queue.loadQueue()).first.id, 'c');

      await reconnect();

      final mine = all.where((l) => l.ownerId == userId && !l.isCompleted);
      expect(database.lists.keys.toSet(), mine.map((l) => l.id).toSet());
      for (final l in mine) {
        expect(database.itemsOf(l.id), hasLength(2));
      }
      expect(await queue.loadQueue(), isEmpty);
    });

    test('Guarda uma cópia dos dados originais', () async {
      await openApp();
      final backup =
          jsonDecode(repository.prefs.getString(LocalIdMigration.backupKey)!)
              as Map<String, dynamic>;
      expect(backup['shopping_items_list-1'], contains('Banana'));
      expect(backup['shopping_lists'], contains('list-1'));
      expect(backup, contains('pending_sync_queue'));
    });

    test('Interrompida e repetida, chega ao mesmo resultado', () async {
      final prefs = await SharedPreferences.getInstance();
      final originalLists = prefs.getString('shopping_lists')!;
      final repo = ShoppingRepository(prefs);
      final q = SyncQueueRepository(prefs);
      final contents = {
        for (final k in prefs.getKeys().where((k) => k.contains('_list-')))
          k: prefs.getString(k)!,
      };

      await LocalIdMigration(repo, q).run();
      final lists = prefs.getString('shopping_lists');
      final queued = (await q.loadQueue()).length;

      // Como se tivesse parado depois da fila e antes de gravar as listas
      await prefs.remove('local_ids_migrated');
      await prefs.setString('shopping_lists', originalLists);
      for (final e in contents.entries) {
        await prefs.setString(e.key, e.value);
      }
      await LocalIdMigration(repo, q).run();

      expect(prefs.getString('shopping_lists'), lists);
      expect(await q.loadQueue(), hasLength(queued));
    });
  });
}
