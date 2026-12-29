import 'package:checklist_app/core/services/sync_service.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/shopping_list/data/cloud_account.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/models/category.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_item.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_list.dart';
import 'package:checklist_app/features/shopping_list/screens/lists_screen.dart';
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
    test('Não lê enquanto houver alteração sem enviar', () async {
      await openApp();
      await createList('Feira');
      await settle();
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
