import 'package:checklist_app/core/services/sync_service.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/shopping_list/data/cloud_account.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/models/category.dart';
import 'package:checklist_app/features/shopping_list/models/item_sort.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_item.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_list.dart';
import 'package:checklist_app/features/shopping_list/screens/lists_screen.dart';
import 'package:checklist_app/features/shopping_list/services/cloud_merge.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:flutter/material.dart' hide Row;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fakes.dart';

const userId = '11111111-1111-4111-8111-111111111111';
const otherUser = '99999999-9999-4999-8999-999999999999';

void main() {
  late FakeConnectivity connectivity;
  late FakeDatabase database;
  late SyncService sync;
  late ShoppingRepository repository;
  late SyncQueueRepository queue;
  late UserIdentityService identity;
  late ShoppingListController controller;
  final devices = <String, Map<String, Object>>{};
  var device = 'A';
  var isOpen = false;

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 60));

  Future<void> openApp({String? user = userId}) async {
    repository = await ShoppingRepository.create();
    queue = await SyncQueueRepository.create();
    sync = SyncService(
      queueRepo: queue,
      supabaseService: database,
      connectivity: connectivity,
      retryDelay: (_) => const Duration(milliseconds: 5),
    );
    identity = UserIdentityService();
    await identity.initialize();
    identity.updateAuthenticatedUserId(user);
    controller = ShoppingListController(repository, identity)
      ..setSupabaseContext(database, user)
      ..setSyncService(sync);
    isOpen = true;
    await sync.initialize();
    await controller.initialize();
  }

  /// Fecha o app e o abre em outro aparelho, com os dados que houver nele.
  Future<void> switchTo(String name) async {
    sync.dispose();
    final prefs = repository.prefs;
    devices[device] = {for (final k in prefs.getKeys()) k: prefs.get(k)!};
    device = name;
    SharedPreferences.setMockInitialValues(devices[name] ?? {});
    await openApp();
    await settle();
  }

  setUp(() {
    devices.clear();
    device = 'A';
    SharedPreferences.setMockInitialValues({});
    connectivity = FakeConnectivity()..online = true;
    database = FakeDatabase(connectivity)..currentUserId = userId;
  });
  tearDown(() {
    if (isOpen) sync.dispose();
    isOpen = false;
  });

  Future<ShoppingList> createList(String name) async {
    final list = await controller.addShoppingList(name);
    await controller.setActiveList(list.id);
    return controller.activeList!;
  }

  test('Aparelho novo mostra listas, itens e histórico', () async {
    await openApp();
    final bought = await createList('Comprada');
    await controller.addItem('Café', null);
    await controller.finalizeList(
      bought.id,
      location: 'Mercado',
      date: DateTime(2026, 12, 28),
      totalSpent: 12.34,
    );
    final list = await createList('Feira');
    final category = await controller.addCategory('Frutas');
    await controller.editCategoryColor(category.id, 0xFF10B981);
    await controller.addItem(
      'Queijo',
      category.id,
      quantityValue: 500,
      quantityUnit: 'g',
      priceValue: 10,
      priceUnit: 'kg',
      totalValue: 5,
    );
    await controller.addItem('Sal', null);
    await controller.toggleItemCheck(controller.allItems.last.id);
    await controller.toggleFavorite(list.id);
    await settle();

    await switchTo('B');

    final feira = controller.activeLists.single;
    expect((feira.name, feira.isFavorite), ('Feira', true));
    await controller.setActiveList(feira.id);
    expect(controller.semCategoria, isNotNull);
    final cat = controller.categories.single;
    expect((cat.name, cat.colorValue), ('Frutas', 0xFF10B981));
    final cheese = controller.getItemsByCategory(cat.id).single;
    expect(
      (cheese.name, cheese.quantityValue, cheese.quantityUnit),
      ('Queijo', 500.0, 'g'),
    );
    expect(
      (cheese.priceValue, cheese.priceUnit, cheese.totalValue),
      (10.0, 'kg', 5.0),
    );
    final salt = controller.getItemsByCategory(null).single;
    expect((salt.name, salt.isChecked), ('Sal', true));

    final history = controller.completedLists.single;
    expect(
      (history.purchaseLocation, history.purchaseDate, history.totalSpent),
      ('Mercado', DateTime(2026, 12, 28), 12.34),
    );
    expect((await repository.loadItems(history.id)).single.name, 'Café');
    expect(await queue.loadQueue(), isEmpty);
  });

  test('Alterações vão e voltam entre os aparelhos', () async {
    await openApp();
    final list = await createList('Feira');
    await controller.addItem('Banana', null);
    await controller.addItem('Sal', null);
    await createList('Farmácia');
    await settle();

    await switchTo('B');
    await controller.setActiveList(list.id);
    await controller.editItem(controller.allItems.first.id, name: 'Maçã');
    await controller.removeItem(controller.allItems.last.id);
    await controller.deleteShoppingList(controller.shoppingLists.last.id);
    await settle();

    await switchTo('A');
    expect(controller.shoppingLists.single.name, 'Feira');
    await controller.setActiveList(list.id);
    expect(controller.allItems.map((i) => i.name), ['Maçã']);
  });

  group('Proteção dos dados do aparelho', () {
    test('Alteração recusada é mantida e não impede a leitura', () async {
      await openApp();
      final list = await createList('Feira');
      await settle();
      expect(await controller.refreshFromCloud(), CloudRefreshResult.updated);
      database.refusedNames.add('Ruim');
      await controller.addItem('Ruim', null);
      await settle();
      database.lists[list.id]!['nome'] = 'Feira da semana';

      expect(await controller.refreshFromCloud(), CloudRefreshResult.updated);
      expect(controller.activeList!.name, 'Feira da semana');
      expect(controller.allItems.single.name, 'Ruim');
      expect(sync.failedCount, 1);
    });

    test('Primeira conferência espera o envio', () async {
      await openApp();
      await createList('Feira');
      await settle();
      await repository.prefs.remove('cloud_reconciled_$userId');
      database.refusedNames.add('Ruim');
      await controller.addItem('Ruim', null);
      await settle();

      expect(await controller.refreshFromCloud(), CloudRefreshResult.pending);
      expect(controller.allItems.single.name, 'Ruim');
    });

    test('Alteração feita durante a leitura não se perde', () async {
      await openApp();
      await createList('Feira');
      await controller.addItem('Banana', null);
      await settle();
      database.onFetch = () async {
        database.onFetch = null;
        await controller.editItem(controller.allItems.single.id, name: 'Uva');
        await controller.addItem('Sal', null);
      };

      expect(await controller.refreshFromCloud(), CloudRefreshResult.updated);

      expect(controller.allItems.map((i) => i.name), ['Uva', 'Sal']);
      expect(
        (await repository.loadItems(
          controller.activeListId!,
        )).map((i) => i.name),
        ['Uva', 'Sal'],
      );
    });

    test('Offline mantém tudo como está', () async {
      await openApp();
      await createList('Feira');
      await settle();
      connectivity.online = false;
      expect(await controller.refreshFromCloud(), CloudRefreshResult.offline);
      expect(controller.shoppingLists, hasLength(1));
    });

    test('Falha na leitura mantém tudo como está', () async {
      await openApp();
      await createList('Feira');
      await settle();
      database.onFetch = () async => throw Exception('erro');
      expect(await controller.refreshFromCloud(), CloudRefreshResult.failed);
      expect(controller.shoppingLists, hasLength(1));
      expect(controller.isRefreshing, false);
    });

    test('Troca de conta durante a leitura não mistura listas', () async {
      await openApp();
      await createList('Da primeira');
      await settle();
      database.onFetch = () async {
        database.onFetch = null;
        database.currentUserId = otherUser;
        identity.updateAuthenticatedUserId(otherUser);
        controller.setSupabaseContext(database, otherUser);
        await controller.reloadIfOwnerChanged();
      };
      await controller.refreshFromCloud();
      await settle();

      expect(controller.shoppingLists, isEmpty);
      expect(
        (await repository.loadShoppingLists(userId)).single.name,
        'Da primeira',
      );
    });

    test('Listas de visitante não são alteradas', () async {
      await openApp(user: null);
      final guest = controller.shoppingLists.single;
      expect(await controller.refreshFromCloud(), CloudRefreshResult.signedOut);

      identity.updateAuthenticatedUserId(userId);
      controller.setSupabaseContext(database, userId);
      await controller.reloadIfOwnerChanged();
      await settle();

      expect(controller.shoppingLists, isEmpty);
      expect(await repository.loadShoppingLists(guest.ownerId), [guest]);
    });

    test(
      'Lista aberta excluída em outro aparelho deixa de ser ativa',
      () async {
        await openApp();
        final list = await createList('Feira');
        await createList('Farmácia');
        await controller.setActiveList(list.id);
        await settle();
        // A conferência inicial, em que o aparelho tem prioridade, já ocorreu
        expect(await controller.refreshFromCloud(), CloudRefreshResult.updated);
        await database.deleteList(list.id);

        await controller.refreshFromCloud();
        await controller.addItem('Perdido', null);

        expect(controller.activeList, isNull);
        expect(controller.shoppingLists.single.name, 'Farmácia');
        expect(await repository.loadItems(list.id), isEmpty);
      },
    );
  });

  group('Dois aparelhos', () {
    late String listId;
    late String categoryId;

    Map<String, ShoppingItem> itemsByName() => {
      for (final item in controller.allItems) item.name: item,
    };

    /// Os dois aparelhos com a mesma lista: Banana e Sal em Frutas.
    /// Termina no aparelho B, offline.
    Future<void> prepare() async {
      await openApp();
      listId = (await createList('Feira')).id;
      categoryId = (await controller.addCategory('Frutas')).id;
      await controller.addItem('Banana', categoryId);
      await controller.addItem('Sal', categoryId);
      await settle();
      await switchTo('B');
      await controller.setActiveList(listId);
      connectivity.online = false;
    }

    /// Volta ao aparelho A, com conexão, como se B ainda estivesse offline.
    Future<void> goToA() async {
      connectivity.online = true;
      await switchTo('A');
      await controller.setActiveList(listId);
    }

    /// Reconecta B, que envia o que tem e lê a nuvem.
    Future<void> goToB() async {
      await settle();
      await switchTo('B');
      await controller.setActiveList(listId);
      await controller.refreshFromCloud();
      await settle();
    }

    /// O aparelho atual, a nuvem e o outro aparelho terminam iguais.
    Future<void> expectSame(Set<String> names) async {
      expect(itemsByName().keys.toSet(), names);
      expect({
        for (final i in database.itemsOf(listId))
          if (i['removido'] != true) i['nome'],
      }, names);
      expect(await queue.loadQueue(), isEmpty);
      expect(sync.failedCount, 0);
      await goToA();
      expect(itemsByName().keys.toSet(), names);
    }

    test('Itens e campos diferentes: tudo é mantido', () async {
      await prepare();
      await controller.editItem(itemsByName()['Banana']!.id, name: 'Maçã');
      await controller.addItem('De B', null);

      await goToA();
      await controller.toggleItemCheck(itemsByName()['Banana']!.id);
      await controller.editItem(itemsByName()['Sal']!.id, name: 'Sal grosso');
      await controller.addItem('De A', null);

      await goToB();
      expect(itemsByName()['Maçã']!.isChecked, true);
      await expectSame({'Maçã', 'Sal grosso', 'De A', 'De B'});
    });

    test('Mesmo campo: vale a alteração que chegou por último', () async {
      await prepare();
      await controller.editItem(itemsByName()['Banana']!.id, name: 'De B');
      await goToA();
      await controller.editItem(itemsByName()['Banana']!.id, name: 'De A');

      await goToB();
      await expectSame({'De B', 'Sal'});
    });

    test('Item excluído em um só some se o outro não o alterou', () async {
      await prepare();
      await controller.editItem(itemsByName()['Sal']!.id, name: 'Sal grosso');
      await goToA();
      await controller.removeItem(itemsByName()['Banana']!.id);
      await controller.removeItem(itemsByName()['Sal']!.id);

      await goToB();
      await expectSame({'Sal grosso'});
    });

    test('Exclusão feita offline chega ao outro aparelho', () async {
      await prepare();
      await controller.removeItem(itemsByName()['Banana']!.id);
      await goToA();
      expect(itemsByName(), contains('Banana'));

      await goToB();
      await expectSame({'Sal'});
    });

    test('Categoria excluída no outro: itens ficam sem categoria', () async {
      await prepare();
      await controller.addItem('Uva', categoryId);
      await goToA();
      await controller.removeCategory(categoryId);

      await goToB();
      expect(controller.categories, isEmpty);
      expect(itemsByName()['Uva']!.categoryId, isNull);
      await expectSame({'Banana', 'Sal', 'Uva'});
    });

    test('Categoria de mesmo nome criada nos dois vira uma só', () async {
      await prepare();
      final fromB = await controller.addCategory('Limpeza');
      await controller.addItem('Sabão', fromB.id);
      await controller.addItem('Uva', null);
      await controller.moveItemToCategory(itemsByName()['Uva']!.id, fromB.id);
      await controller.editCategoryColor(fromB.id, 0xFF10B981);
      await goToA();
      final fromA = await controller.addCategory('Limpeza');
      await controller.addItem('Esponja', fromA.id);

      await goToB();
      expect(controller.categories.map((c) => c.name), ['Frutas', 'Limpeza']);
      expect(
        controller.getItemsByCategory(fromA.id).map((i) => i.name).toSet(),
        {'Sabão', 'Uva', 'Esponja'},
      );
      expect(database.categories[fromA.id]!['cor_hex'], '#10B981');
      await expectSame({'Banana', 'Sal', 'Sabão', 'Uva', 'Esponja'});
    });

    test('Ordem dos itens é a mesma nos dois aparelhos', () async {
      List<String> names() => [
        for (final i in controller.getItemsByCategory(categoryId)) i.name,
      ];
      await prepare();
      await controller.addItem('Abacaxi', categoryId);
      await controller.setItemSort(ItemSort.nameAsc);
      expect(names(), ['Abacaxi', 'Banana', 'Sal']);

      await goToA();
      expect(names(), ['Banana', 'Sal']);
      await goToB();
      await goToA();
      expect(controller.itemSort, ItemSort.nameAsc);
      expect(names(), ['Abacaxi', 'Banana', 'Sal']);

      await controller.setItemSort(ItemSort.manual);
      await controller.reorderItem(itemsByName()['Sal']!.id, 0);
      await controller.setItemSort(ItemSort.newest);
      await goToB();
      expect(controller.itemSort, ItemSort.newest);
      // A ordem manual feita em A é recuperada em B
      await controller.setItemSort(ItemSort.manual);
      expect(names(), ['Sal', 'Abacaxi', 'Banana']);
      await controller.addItem('Uva', categoryId);
      expect(names().last, 'Uva');
      await goToA();
      await controller.refreshFromCloud();
      expect(names(), ['Sal', 'Abacaxi', 'Banana', 'Uva']);
      expect(await queue.loadQueue(), isEmpty);
    });

    test('Categoria repetida é unida sem reabrir o app', () async {
      await prepare();
      final fromB = await controller.addCategory('Limpeza');
      await controller.addItem('Sabão', fromB.id);
      // O aparelho A criou a mesma categoria enquanto B estava offline
      const fromA = '22222222-2222-4222-8222-222222222222';
      connectivity.online = true;
      await database.insertCategory(
        id: fromA,
        listId: listId,
        name: 'Limpeza',
        corHex: '#10B981',
        ordem: 9,
      );
      await sync.processQueue();
      expect(sync.failedCount, 1);

      expect(await controller.refreshFromCloud(), CloudRefreshResult.updated);
      await settle();
      expect(controller.categories.map((c) => c.name), ['Frutas', 'Limpeza']);
      expect(controller.getItemsByCategory(fromA).single.name, 'Sabão');
      await expectSame({'Banana', 'Sal', 'Sabão'});
    });

    test(
      'Lista excluída no outro: o que faltava enviar é descartado',
      () async {
        await prepare();
        await controller.addItem('Uva', null);
        final other = await controller.addShoppingList('Outra');
        await goToA();
        await controller.deleteShoppingList(listId);

        await goToB();
        expect(controller.shoppingLists.map((l) => l.id), [other.id]);
        expect(await queue.loadQueue(), isEmpty);
        expect(sync.failedCount, 0);
      },
    );

    test('Lista finalizada no outro: vale a compra registrada', () async {
      await prepare();
      await controller.addItem('Uva', null);
      await controller.finalizeList(
        listId,
        location: 'De B',
        date: DateTime(2026, 12, 29),
        totalSpent: 9,
      );
      await goToA();
      await controller.finalizeList(
        listId,
        location: 'De A',
        date: DateTime(2026, 12, 28),
        totalSpent: 5,
      );

      await goToB();
      expect(controller.completedLists.single.purchaseLocation, 'De A');
      expect((await repository.loadItems(listId)).map((i) => i.name), [
        'Banana',
        'Sal',
      ]);
      expect(await queue.loadQueue(), isEmpty);
      expect(sync.failedCount, 0);
    });

    test('Pendências de todos os tipos aparecem como no aparelho', () async {
      await prepare();
      await controller.renameShoppingList(listId, 'Renomeada');
      await controller.toggleFavorite(listId);
      await controller.editCategory(categoryId, 'Hortifruti');
      await controller.toggleCategoryCollapse(categoryId);
      final banana = itemsByName()['Banana']!.id;
      await controller.editItem(
        banana,
        quantityValue: 500,
        quantityUnit: 'g',
        priceValue: 10,
        priceUnit: 'kg',
        totalValue: 5,
      );
      await controller.moveItemToCategory(banana, null);
      await controller.toggleItemCheck(banana);
      final created = await controller.addShoppingList('Nova');
      await controller.setActiveList(created.id);
      await controller.addItem('Café', null);
      await controller.finalizeList(
        created.id,
        location: 'Mercado',
        date: DateTime(2026, 12, 29),
        totalSpent: 7.5,
      );
      final pending = await sync.unsentOperations();

      final cloud = await (database..connectivity.online = true).fetchAccount();
      connectivity.online = false;
      final contents = {
        for (final l in controller.shoppingLists)
          l.id: (
            categories: await repository.loadCategories(l.id),
            items: await repository.loadItems(l.id),
          ),
      };
      final merged = mergePendingOperations(
        cloud: cloud,
        pending: pending,
        localLists: controller.shoppingLists,
        localContents: contents,
      );

      Object listState(ShoppingList l) => (
        l.id,
        l.name,
        l.isFavorite,
        l.isCompleted,
        l.purchaseLocation,
        l.purchaseDate,
        l.totalSpent,
      );
      Object categoryState(Category c) =>
          (c.id, c.name, c.colorValue, c.isCollapsed, c.sortOrder);
      Object itemState(ShoppingItem i) => (
        (i.id, i.name, i.categoryId, i.isChecked, i.checkedAt),
        (i.quantityValue, i.quantityUnit, i.priceValue, i.priceUnit),
        i.totalValue,
      );
      expect(
        merged.lists.map(listState).toSet(),
        controller.shoppingLists.map(listState).toSet(),
      );
      for (final MapEntry(key: id, value: local) in contents.entries) {
        expect(
          merged.contents[id]!.categories.map(categoryState).toSet(),
          local.categories
              .where((c) => c.id != semCategoriaId)
              .map(categoryState)
              .toSet(),
        );
        expect(
          merged.contents[id]!.items.map(itemState).toSet(),
          local.items.map(itemState).toSet(),
        );
      }
      expect(merged.obsoleteIds, isEmpty);
      expect(merged.corrected, isEmpty);
    });
  });

  test('Primeira leitura corrige a nuvem com o que está no aparelho', () async {
    await openApp();
    final list = await createList('Feira');
    final category = await controller.addCategory('Frutas');
    await controller.addItem('Banana', category.id);
    await controller.addItem('Sal', null);
    await controller.addItem('Removido', null);
    await settle();
    final [banana, salt, removed] = controller.allItems;

    // Diferenças deixadas por versões antigas
    database.lists[list.id]!['favorita'] = false;
    database.items[banana.id]!['categoria_id'] = null;
    database.items[banana.id]!['nome'] = 'Antigo';
    database.items.remove(salt.id);
    database.items[removed.id]!['removido'] = true;
    await database.insertItem(
      id: '44444444-4444-4444-8444-444444444444',
      listId: list.id,
      categoryId: null,
      nome: 'Sobra',
      quantidadeCompra: 1,
      unidadeCompra: 'und',
      precoCentavos: 0,
      unidadePreco: 'und',
      fatorConversao: 1,
      totalCentavos: 0,
      completo: false,
      origem: 'manual',
      ordem: 9,
    );
    await database.insertCategory(
      id: '55555555-5555-4555-8555-555555555555',
      listId: list.id,
      name: 'Limpeza',
      corHex: '#E3F2FD',
      ordem: 5,
    );
    await database.insertList(
      id: '66666666-6666-4666-8666-666666666666',
      userId: userId,
      name: 'Só na nuvem',
    );
    final prefs = repository.prefs;
    await repository.saveShoppingLists([
      controller.activeList!.copyWith(isFavorite: true),
    ], userId);
    await repository.saveCategories(list.id, [
      Category(id: semCategoriaId, name: 'Sem categoria'),
      // Mesmo nome de uma categoria que sobrou na nuvem, com outro ID
      controller.categories.single.copyWith(name: 'Limpeza'),
    ]);
    await prefs.remove('cloud_reconciled_$userId');

    await switchTo('A');

    expect(database.lists[list.id]!['favorita'], true);
    expect(database.categories.values.map((c) => c['nome']), ['Limpeza']);
    expect(
      {
        for (final i in database.itemsOf(list.id))
          if (i['removido'] != true) i['nome'],
      },
      {'Banana', 'Sal', 'Removido'},
    );
    expect(database.items[banana.id]!['categoria_id'], category.id);
    expect(controller.shoppingLists.map((l) => l.name), {
      'Feira',
      'Só na nuvem',
    });
    await controller.setActiveList(list.id);
    expect(controller.allItems, hasLength(3));
    expect(prefs.containsKey('cloud_reconciled_$userId'), false);
    expect(
      repository.prefs.getString('backup_before_cloud_read_$userId'),
      contains('Banana'),
    );
    expect(await queue.loadQueue(), isEmpty);

    // Sem diferenças, não há nada a corrigir
    final requests = database.requests;
    await repository.prefs.remove('cloud_reconciled_$userId');
    expect(await controller.refreshFromCloud(), CloudRefreshResult.updated);
    expect(database.requests, requests);
  });

  test('Converte linhas do Supabase com campos vazios', () {
    const stamp = '2026-12-28T12:00:00+00:00';
    final account = CloudAccount.fromRows(
      lists: [
        {
          'id': 'l',
          'nome': 'Feira',
          'usuario_id': userId,
          'criado_em': stamp,
          'atualizado_em': stamp,
          'status': 'ativa',
          'favorita': false,
        },
      ],
      categories: [
        {
          'id': 'c',
          'lista_id': 'l',
          'nome': 'Frutas',
          'cor_hex': null,
          'ordem': 1,
          'colapsada': false,
          'criado_em': stamp,
          'atualizado_em': stamp,
        },
      ],
      items: [
        {
          'id': 'i',
          'lista_id': 'l',
          'categoria_id': 'excluida',
          'nome': 'Ovos',
          'quantidade_compra': 2, // inteiro, como o JSON pode trazer
          'unidade_compra': 'caixa',
          'preco_base_centavos': null,
          'unidade_preco': null,
          'valor_total_centavos': 0,
          'completo': false,
          'completo_em': null,
          'origem': 'llm',
          'ordem': 0,
          'criado_em': stamp,
          'atualizado_em': stamp,
          'removido_em': null,
        },
      ],
      history: [],
    );

    final content = account.contents['l']!;
    final item = content.items.single;
    expect(content.categories.single.colorValue, 0xFFE3F2FD);
    expect(
      (item.categoryId, item.quantityValue, item.priceUnit),
      (null, 2.0, 'caixa'),
    );
    expect(item.origem, ItemOrigem.llm);
    expect(account.lists.single.createdAt.isUtc, false);
  });

  testWidgets('Puxar a tela mostra a lista e o progresso da nuvem', (
    tester,
  ) async {
    await initializeDateFormatting('pt_BR');
    late String listId;
    await tester.runAsync(() async {
      await openApp();
      listId = (await createList('Feira')).id;
      await controller.addItem('Banana', null);
      await createList('Outra');
      await settle();
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const MaterialApp(home: ListsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('0/1'), findsOneWidget);

    // Alteração feita em outro aparelho
    database.items.values.single['completo'] = true;
    database.lists[listId]!['nome'] = 'Feira da semana';
    await tester.fling(find.text('Feira'), const Offset(0, 400), 1000);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('Feira da semana'), findsOneWidget);
    expect(find.textContaining('1/1'), findsOneWidget);
  });
}
