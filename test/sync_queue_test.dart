import 'dart:io';

import 'package:checklist_app/core/services/sync_service.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/models/pending_operation.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_item.dart';
import 'package:checklist_app/features/shopping_list/services/sync_operations.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'helpers/fakes.dart';

const userId = '11111111-1111-4111-8111-111111111111';

/// Garantias da fila: nada se perde, nada se duplica e a ordem é mantida.
void main() {
  late SyncQueueRepository queue;
  late FakeConnectivity connectivity;
  late FakeDatabase database;
  late SyncService sync;
  late ShoppingListController controller;
  late List<int> delays;

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 60));

  /// Abre o app mantendo o banco e os dados do aparelho.
  Future<void> openApp() async {
    queue = await SyncQueueRepository.create();
    delays = [];
    sync = SyncService(
      queueRepo: queue,
      supabaseService: database,
      connectivity: connectivity,
      retryDelay: (attempt) {
        delays.add(attempt);
        return const Duration(milliseconds: 5);
      },
    );
    final identity = UserIdentityService();
    await identity.initialize();
    identity.updateAuthenticatedUserId(userId);
    controller = ShoppingListController(
      await ShoppingRepository.create(),
      identity,
    );
    controller
      ..setSupabaseContext(database, userId)
      ..setSyncService(sync);
    await sync.initialize();
    await controller.initialize();
  }

  Future<String> newList() async {
    final list = await controller.addShoppingList('Feira');
    await controller.setActiveList(list.id);
    return list.id;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    connectivity = FakeConnectivity()..online = true;
    database = FakeDatabase(connectivity)..currentUserId = userId;
    await openApp();
  });

  tearDown(() => sync.dispose());

  group('Falhas temporárias', () {
    test('Queda de rede no meio do envio não perde nem duplica', () async {
      connectivity.online = false;
      final listId = await newList();
      final category = await controller.addCategory('Frutas');
      for (final name in ['A', 'B', 'C']) {
        await controller.addItem(name, category.id);
      }
      database.onRequest = (request) {
        if (request == 4) throw const SocketException('queda');
      };

      connectivity.reconnect();
      await settle();

      expect(database.itemsOf(listId).map((i) => i['nome']), ['A', 'B', 'C']);
      expect(await queue.loadQueue(), isEmpty);
      expect(sync.status, SyncStatusState.idle);
    });

    test('Continua tentando além de quatro falhas', () async {
      database.onRequest = (request) {
        if (request <= 8) throw const SocketException('instável');
      };
      final listId = await newList();
      await Future.delayed(const Duration(milliseconds: 200));

      expect(delays, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(database.lists.keys, [listId]);
    });

    test('O intervalo cresce até o limite de 5 minutos', () {
      expect(
        [
          1,
          2,
          3,
          6,
          7,
          50,
        ].map((n) => SyncService.defaultRetryDelay(n).inSeconds),
        [5, 10, 20, 160, 300, 300],
      );
    });

    test('Resposta perdida não duplica ao repetir', () async {
      database.loseNextResponse = true;
      final listId = await newList();
      await settle();

      expect(database.requests, 2);
      expect(database.lists.keys, [listId]);
      expect(await queue.loadQueue(), isEmpty);
    });

    test('Sessão sem permissão espera em vez de descartar', () async {
      database.onRequest = (request) {
        if (request == 1) {
          throw const PostgrestException(
            message: 'permission denied for table listas_do_usuario',
            code: '42501',
          );
        }
      };
      final listId = await newList();
      await settle();

      expect(delays, [1]);
      expect(database.lists.keys, [listId]);
    });

    test('App fechado com pendências envia ao reabrir', () async {
      connectivity.online = false;
      final listId = await newList();
      await controller.addItem('Banana', null);
      sync.dispose();

      connectivity.online = true;
      await openApp();
      await settle();

      expect(database.itemsOf(listId).single['nome'], 'Banana');
      expect(await queue.loadQueue(), isEmpty);
    });
  });

  test('Edições seguidas chegam na ordem em que foram feitas', () async {
    final listId = await newList();
    await controller.addItem('Banana', null);
    final id = controller.allItems.single.id;
    // Sem esperar o envio da criação
    await controller.editItem(id, name: 'Maçã');
    await controller.toggleItemCheck(id);
    await controller.editItem(id, name: 'Uva');
    await settle();

    final item = database.itemsOf(listId).single;
    expect(item['nome'], 'Uva');
    expect(item['completo'], true);
    expect(await queue.loadQueue(), isEmpty);
  });

  test('Offline informa que a alteração ficou esperando', () async {
    connectivity.online = false;
    expect((await controller.addShoppingList('A')).wasQueuedForSync, true);
    connectivity.online = true;
    expect((await controller.addShoppingList('B')).wasQueuedForSync, false);
  });

  group('Recusas do banco', () {
    /// Recusa as operações sobre [name].
    void refuse(String name) {
      database.refusedNames.add(name);
    }

    test('Operação recusada fica guardada e não trava as demais', () async {
      final listId = await newList();
      refuse('Ruim');
      await controller.addItem('Ruim', null);
      final badId = controller.allItems.single.id;
      await controller.editItem(badId, name: 'Corrigido');
      await controller.addItem('Bom', null);
      await settle();

      expect(database.itemsOf(listId).map((i) => i['nome']), ['Bom']);
      expect(sync.status, SyncStatusState.error);
      expect(sync.failedCount, 1);
      // A edição depende da criação recusada: espera, em vez de se perder
      expect(sync.pendingCount, 1);
      expect(sync.lastError, isNotNull);

      // Resolvida a causa, tudo é enviado ao reabrir
      database.refusedNames.clear();
      sync.dispose();
      await openApp();
      await settle();
      expect(database.itemsOf(listId).map((i) => i['nome']).toSet(), {
        'Bom',
        'Corrigido',
      });
      expect(sync.status, SyncStatusState.idle);
    });

    test('Itens de categoria recusada esperam por ela', () async {
      final listId = await newList();
      refuse('Ruim');
      final category = await controller.addCategory('Ruim');
      await controller.addItem('Banana', category.id);
      await controller.addItem('Sal', null);
      await settle();
      expect(database.itemsOf(listId).map((i) => i['nome']), ['Sal']);

      database.refusedNames.clear();
      await sync.retryFailed();
      await settle();
      expect(database.itemsOf(listId), hasLength(2));
      expect(await queue.loadQueue(), isEmpty);
    });

    test('Excluir o registro recusado limpa a falha', () async {
      final listId = await newList();
      refuse('Ruim');
      await controller.addItem('Ruim', null);
      await settle();
      await controller.removeItem(controller.allItems.single.id);
      await settle();
      expect(await queue.loadQueue(), isEmpty);

      final category = await controller.addCategory('Ruim');
      await controller.addItem('Banana', category.id);
      await controller.moveItemToCategory(controller.allItems.single.id, null);
      await settle();
      await controller.deleteCategory(category.id);
      await settle();
      expect(database.itemsOf(listId).single['nome'], 'Banana');
      expect(await queue.loadQueue(), isEmpty);
      expect(sync.status, SyncStatusState.idle);
    });

    test('Excluir lista recusada descarta o conteúdo dela', () async {
      refuse('Feira');
      final listId = await newList();
      await controller.addCategory('Frutas');
      await controller.addItem('Banana', null);
      await controller.editItem(controller.allItems.single.id, name: 'Uva');
      await settle();
      expect(await queue.loadQueue(), hasLength(4));

      await controller.deleteShoppingList(listId);
      expect(await queue.loadQueue(), isEmpty);
    });

    test('Operação malformada não trava a fila', () async {
      final listId = await newList();
      await sync.enqueue(
        syncOperation(PendingOperationType.createCategory, {
          'id': userId,
          'listId': listId,
        }),
      );
      await controller.addItem('Banana', null);
      await settle();

      expect(database.itemsOf(listId).single['nome'], 'Banana');
      expect(sync.failedCount, 1);
    });
  });

  test('Excluir categoria remove os itens dela na nuvem', () async {
    final listId = await newList();
    final category = await controller.addCategory('Frutas');
    await controller.addItem('Banana', category.id);
    await controller.deleteCategory(category.id);
    await settle();

    expect(database.itemsOf(listId).single['removido'], true);
    expect(database.categories, isEmpty);
  });

  group('A nuvem reflete o aparelho', () {
    test('Mover para "Sem categoria" limpa a categoria', () async {
      final listId = await newList();
      final category = await controller.addCategory('Frutas');
      await controller.addItem('Banana', category.id);
      await settle();
      expect(database.itemsOf(listId).single['categoria_id'], category.id);

      final id = controller.allItems.single.id;
      await controller.moveItemToCategory(id, semCategoriaId);
      await settle();
      expect(database.itemsOf(listId).single['categoria_id'], isNull);

      // Uma edição comum não mexe na categoria
      await controller.moveItemToCategory(id, category.id);
      await controller.editItem(id, name: 'Maçã');
      await settle();
      expect(database.itemsOf(listId).single['categoria_id'], category.id);
    });

    test('Total é igual ao do aparelho com unidades diferentes', () async {
      final listId = await newList();
      Future<void> add(String name, double q, String qUnit, String pUnit) =>
          controller.addItem(
            name,
            null,
            quantityValue: q,
            quantityUnit: qUnit,
            priceValue: 10,
            priceUnit: pUnit,
            totalValue: ShoppingItem.calculateTotal(q, qUnit, 10, pUnit),
          );
      await add('Queijo', 500, 'g', 'kg');
      await add('Suco', 2, 'L', 'ml');
      await add('Leite', 3, 'caixa', 'caixa');
      await add('Ovos', 1, 'caixa', 'kg');
      await settle();

      Map<Object?, Object?> cloud() => {
        for (final i in database.itemsOf(listId)) i['nome']: i['total'],
      };
      Map<Object?, Object?> local() => {
        for (final i in controller.allItems) i.name: toCents(i.totalValue),
      };
      expect(cloud(), {
        'Queijo': 500,
        'Suco': 2000000,
        'Leite': 3000,
        'Ovos': 0,
      });
      expect(cloud(), local());

      final cheese = controller.allItems.firstWhere((i) => i.name == 'Queijo');
      await controller.editItem(
        cheese.id,
        quantityValue: 2,
        quantityUnit: 'kg',
        totalValue: 20,
      );
      await settle();
      expect(cloud()['Queijo'], 2000);
      expect(cloud(), local());
    });

    test('Favorito é enviado ao marcar e desmarcar', () async {
      final listId = await newList();
      await controller.toggleFavorite(listId);
      await settle();
      expect(database.lists[listId]?['favorita'], true);

      await controller.toggleFavorite(listId);
      await settle();
      expect(database.lists[listId]?['favorita'], false);
    });

    test('Ordem é enviada quando uma categoria é concluída', () async {
      await newList();
      final first = await controller.addCategory('Frutas');
      await controller.addCategory('Limpeza');
      await controller.addItem('Banana', first.id);
      await controller.toggleItemCheck(controller.allItems.single.id);
      await settle();

      expect(controller.categories.map((c) => c.name), ['Limpeza', 'Frutas']);
      for (final category in controller.categories) {
        expect(database.categories[category.id]?['ordem'], category.sortOrder);
      }

      await controller.addCategory('Bebidas');
      await controller.reorderCategories(2, 0);
      await settle();
      for (final category in controller.categories) {
        expect(database.categories[category.id]?['ordem'], category.sortOrder);
      }
    });

    test('Cor é gravada sempre como #RRGGBB', () async {
      await newList();
      final category = await controller.addCategory('Frutas');
      await settle();
      expect(database.categories[category.id]?['cor_hex'], '#E3F2FD');

      await controller.editCategoryColor(category.id, 0xFF0E1A2B);
      await settle();
      expect(database.categories[category.id]?['cor_hex'], '#0E1A2B');
    });
  });

  group('Finalização', () {
    Future<bool> finalize(String listId) => controller.finalizeList(
      listId,
      location: 'Mercado',
      date: DateTime(2026, 12, 28),
      totalSpent: 12.34,
    );

    test('Offline é enviada ao reconectar, com os itens', () async {
      connectivity.online = false;
      final listId = await newList();
      await controller.addItem('Banana', null);
      expect(await finalize(listId), true);
      expect(controller.completedLists.single.id, listId);

      connectivity.reconnect();
      await settle();

      expect(database.history[listId], {
        'local': 'Mercado',
        'data': DateTime(2026, 12, 28),
        'valor': 1234,
        'itens': ['Banana'],
      });
      expect(database.lists[listId]?['status'], 'finalizada');
      expect(await queue.loadQueue(), isEmpty);
    });

    test('Resposta perdida e toque duplo geram um só registro', () async {
      final listId = await newList();
      await settle();
      database.loseNextResponse = true;
      expect(await finalize(listId), false);
      await finalize(listId);
      await settle();

      expect(database.history, hasLength(1));
      expect(await queue.loadQueue(), isEmpty);
    });

    test(
      'Espera item recusado, para o histórico não sair incompleto',
      () async {
        final listId = await newList();
        database.refusedNames.add('Ruim');
        await controller.addItem('Ruim', null);
        await controller.addItem('Bom', null);
        await finalize(listId);
        await settle();
        expect(database.history, isEmpty);

        // Outras listas não são afetadas
        final other = await newList();
        await finalize(other);
        await settle();
        expect(database.history.keys, [other]);

        database.refusedNames.clear();
        await sync.retryFailed();
        await settle();
        expect(database.history[listId]?['itens'], ['Bom', 'Ruim']);
        expect(await queue.loadQueue(), isEmpty);
      },
    );

    test('Lista recusada não segura a finalização de outra', () async {
      final listId = await newList();
      database.refusedNames.add('Recusada');
      await controller.addShoppingList('Recusada');
      await finalize(listId);
      await settle();

      expect(database.history.keys, [listId]);
      expect(sync.failedCount, 1);
    });

    test('Envia compras antigas que não chegaram ao histórico', () async {
      // Uma já está no histórico; a outra só existe no aparelho
      final sent = await newList();
      await controller.addItem('Café', null);
      await finalize(sent);
      await settle();
      connectivity.online = false;
      final missing = await newList();
      await controller.addItem('Banana', null);
      await finalize(missing);
      await queue.clear();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('history_uploaded_$userId');

      // Sem conexão, tenta de novo na abertura seguinte
      sync.dispose();
      await openApp();
      await settle();
      expect(await queue.loadQueue(), isEmpty);

      connectivity.online = true;
      sync.dispose();
      await openApp();
      await settle();

      expect(database.history.keys, [sent, missing]);
      expect(database.history[missing]?['itens'], ['Banana']);
      expect(await queue.loadQueue(), isEmpty);
      expect(sync.failedCount, 0);
    });
  });
}
