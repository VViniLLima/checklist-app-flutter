import 'dart:async';

import 'package:checklist_app/app_providers.dart';
import 'package:checklist_app/core/services/sync_service.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/auth/data/auth_repository.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/models/pending_operation.dart';
import 'package:checklist_app/features/shopping_list/screens/main_screen.dart';
import 'package:checklist_app/features/shopping_list/services/sync_messages.dart';
import 'package:checklist_app/features/shopping_list/services/sync_operations.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState, User;

import 'helpers/fakes.dart';

const userId = '11111111-1111-4111-8111-111111111111';

class _FakeAuth implements AuthRepository {
  @override
  User? currentUser;

  @override
  Stream<AuthState> get authStateChanges => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late FakeConnectivity connectivity;
  late FakeDatabase database;
  late SyncQueueRepository queue;
  late SyncService sync;
  late ShoppingListController controller;

  setUpAll(() => initializeDateFormatting('pt_BR', null));
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    connectivity = FakeConnectivity()..online = true;
    database = FakeDatabase(connectivity)..currentUserId = userId;
  });

  Future<void> openApp(WidgetTester tester, {bool signedIn = true}) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    queue = await SyncQueueRepository.create();
    final identity = UserIdentityService();
    await identity.initialize();
    final auth = _FakeAuth();
    if (signedIn) {
      auth.currentUser = User(
        id: userId,
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: '2026-01-01T00:00:00Z',
      );
    }
    await tester.pumpWidget(
      MultiProvider(
        key: UniqueKey(),
        providers: buildAppProviders(
          repository: await ShoppingRepository.create(),
          syncQueueRepository: queue,
          userIdentityService: identity,
          authRepository: auth,
          supabaseListService: database,
          connectivity: connectivity,
        ),
        child: const MaterialApp(home: MainScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(MainScreen));
    controller = context.read<ShoppingListController>();
    sync = context.read<SyncService>();
  }

  Future<String> newList(String name) async {
    final list = await controller.addShoppingList(name);
    await controller.setActiveList(list.id);
    return list.id;
  }

  testWidgets('Visitante não vê o indicador', (tester) async {
    await openApp(tester, signedIn: false);
    expect(find.text('Sincronizado'), findsNothing);
    expect(find.text('Offline'), findsNothing);
  });

  testWidgets('Offline mostra o que falta e reconectar envia', (tester) async {
    await openApp(tester);
    expect(find.text('Sincronizado'), findsOneWidget);

    connectivity.online = false;
    await newList('Feira');
    await controller.addItem('Banana', null);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline, 2 pendentes'));
    await tester.pumpAndSettle();
    expect(find.text('Feira: 2 alterações'), findsOneWidget);
    expect(find.text('Tentar novamente'), findsNothing);

    connectivity.reconnect();
    await tester.pumpAndSettle();
    expect(find.text('Sincronizado'), findsNWidgets(2));
    expect(find.text('Feira: 2 alterações'), findsNothing);
    expect(database.items, hasLength(1));
  });

  testWidgets('Servidor sem resposta: aguarda e tenta sozinho', (tester) async {
    await openApp(tester);
    database.onRequest = (_) => throw TimeoutException('fora do ar');
    await newList('Feira');
    await tester.pumpAndSettle();
    expect(find.text('Aguardando envio, 1 pendente'), findsOneWidget);

    database.onRequest = null;
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(find.text('Sincronizado'), findsOneWidget);
  });

  testWidgets('Falha mostra o motivo e permite tentar de novo', (tester) async {
    await openApp(tester);
    await newList('Feira');
    database.refusedNames.add('Ruim');
    await controller.addItem('Ruim', null);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Falha em 1 alteração'));
    await tester.pumpAndSettle();
    expect(find.text('Adicionar o item "Ruim"'), findsOneWidget);
    expect(find.textContaining('Algum valor não é aceito'), findsOneWidget);
    expect(find.textContaining('23514'), findsNothing);

    database.refusedNames.clear();
    await tester.tap(find.text('Tentar novamente'));
    await tester.pumpAndSettle();
    expect(find.text('Sincronizado'), findsNWidgets(2));
    expect(database.items.values.single['nome'], 'Ruim');
  });

  testWidgets('Descartar pede confirmação e iguala o aparelho à nuvem', (
    tester,
  ) async {
    await openApp(tester);
    await newList('Feira');
    await controller.addItem('Bom', null);
    database.refusedNames.add('Ruim');
    final category = await controller.addCategory('Ruim');
    await controller.addItem('Banana', category.id);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Falha em 1 alteração'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Descartar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(sync.failedCount, 1);

    await tester.tap(find.text('Descartar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Descartar').last);
    await tester.pumpAndSettle();

    expect(sync.failedCount, 0);
    expect(await queue.loadQueue(), isEmpty);
    // Só a categoria é desfeita: o item dela fica, sem categoria
    expect(controller.categories, isEmpty);
    expect(controller.getItemsByCategory(null).map((i) => i.name).toSet(), {
      'Bom',
      'Banana',
    });
    expect(database.items, hasLength(2));
  });

  testWidgets('Sem conexão, não permite descartar', (tester) async {
    await openApp(tester);
    await newList('Feira');
    database.refusedNames.add('Ruim');
    await controller.addItem('Ruim', null);
    await tester.pumpAndSettle();
    connectivity.online = false;
    await sync.isOnline();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Offline'));
    await tester.pumpAndSettle();
    final button = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Descartar'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('Categoria repetida se resolve sozinha, sem falha', (
    tester,
  ) async {
    await openApp(tester);
    final listId = await newList('Feira');
    await tester.pumpAndSettle();
    await database.insertCategory(
      id: '22222222-2222-4222-8222-222222222222',
      listId: listId,
      name: 'Limpeza',
      corHex: '#10B981',
      ordem: 9,
    );
    await controller.addCategory('Limpeza');
    await tester.pumpAndSettle();
    expect(find.text('Sincronizado'), findsOneWidget);
    expect(controller.categories, hasLength(1));
  });

  for (final finalized in [false, true]) {
    final event = finalized ? 'finalizada' : 'excluída';
    testWidgets('Lista $event em outro aparelho: avisa até ser visto', (
      tester,
    ) async {
      await openApp(tester);
      final listId = await newList('Feira');
      await controller.addItem('Banana', null);
      await tester.pumpAndSettle();
      connectivity.online = false;
      await controller.addItem('Uva', null);
      await controller.addCategory('Limpeza');
      await controller.toggleItemCheck(controller.allItems.first.id);
      await tester.pumpAndSettle();

      connectivity.online = true;
      if (finalized) {
        await database.finalizeList(
          listId: listId,
          localCompra: 'Mercado',
          dataCompra: DateTime(2026, 12, 29),
          valorTotalCentavos: 100,
          finalizadoEm: DateTime(2026, 12, 29),
        );
      } else {
        await database.deleteList(listId);
      }
      // Só reconecta: o usuário não precisa atualizar nem reabrir o app
      connectivity.reconnect();
      await tester.pumpAndSettle();
      expect(find.textContaining('Falha'), findsNothing);
      final notice = find.textContaining(
        'A lista "Feira" foi $event em outro aparelho. 3 alterações',
      );
      expect(notice, findsOneWidget);

      // Fechado sem confirmar, o aviso volta na próxima abertura
      await openApp(tester);
      expect(notice, findsOneWidget);
      await tester.tap(find.text('Entendi'));
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
      await openApp(tester);
      expect(notice, findsNothing);
    });
  }

  testWidgets('Só criar categoria em lista excluída também avisa', (
    tester,
  ) async {
    await openApp(tester);
    final listId = await newList('Feira');
    await tester.pumpAndSettle();
    connectivity.online = false;
    await controller.addCategory('Limpeza');
    await tester.pumpAndSettle();

    connectivity.online = true;
    await database.deleteList(listId);
    connectivity.reconnect();
    await tester.pumpAndSettle();
    expect(find.textContaining('Falha'), findsNothing);
    expect(find.textContaining('A lista "Feira" foi excluída'), findsOneWidget);
    expect(controller.shoppingLists, isEmpty);
    expect(await queue.loadQueue(), isEmpty);
  });

  testWidgets('Excluir ou finalizar aqui não gera aviso', (tester) async {
    await openApp(tester);
    final first = await newList('Feira');
    await controller.addItem('Banana', null);
    await controller.deleteShoppingList(first);
    final second = await newList('Mercado');
    await controller.addItem('Café', null);
    await controller.finalizeList(
      second,
      location: 'Mercado',
      date: DateTime(2026, 12, 29),
      totalSpent: 1,
    );
    await controller.refreshFromCloud();
    await tester.pumpAndSettle();
    expect(sync.discardedChanges, isEmpty);
    expect(find.text('Alterações não aplicadas'), findsNothing);
    expect(find.text('Sincronizado'), findsOneWidget);
  });

  test('Favorito e ordem dos itens têm descrições próprias', () {
    String describe(Map<String, dynamic> payload) => describeOperation(
      syncOperation(PendingOperationType.updateList, {
        'listId': 'l',
        ...payload,
      }),
      (_) => 'Feira',
    );
    expect(
      describe({'ordenacao': 'a_z'}),
      'Mudar a ordem dos itens da lista "Feira"',
    );
    expect(describe({'favorita': true}), 'Mudar o favorito da lista "Feira"');
  });

  test('Motivos em linguagem simples', () {
    String reason(PendingOperationType type, String error) =>
        describeError(syncOperation(type, {}).copyWith(error: error));
    expect(
      reason(
        PendingOperationType.updateCategory,
        'PostgrestException(message: x, code: 23505, details: y)',
      ),
      contains('categoria com esse nome'),
    );
    expect(
      reason(
        PendingOperationType.updateItem,
        'PostgrestException(message: lista finalizada, code: P0001)',
      ),
      contains('já foi finalizada'),
    );
    expect(
      reason(PendingOperationType.createItem, 'type Null is not a subtype'),
      'A nuvem não aceitou esta alteração.',
    );
  });
}
