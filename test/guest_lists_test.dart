import 'dart:async';

import 'package:checklist_app/app_providers.dart';
import 'package:checklist_app/core/services/sync_service.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/auth/data/auth_repository.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/screens/main_screen.dart';
import 'package:checklist_app/features/shopping_list/screens/settings_screen.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthState, Session, User;

import 'helpers/fakes.dart';

const userId = '11111111-1111-4111-8111-111111111111';
const otherUser = '99999999-9999-4999-8999-999999999999';

class _FakeAuth implements AuthRepository {
  final _changes = StreamController<AuthState>.broadcast();

  @override
  User? currentUser;

  @override
  Stream<AuthState> get authStateChanges => _changes.stream;

  void signInAs(String id) {
    currentUser = User(
      id: id,
      appMetadata: const {},
      userMetadata: const {},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
    );
    _changes.add(
      AuthState(
        AuthChangeEvent.signedIn,
        Session(accessToken: 'teste', tokenType: 'bearer', user: currentUser!),
      ),
    );
  }

  @override
  Future<void> signOut() async {
    currentUser = null;
    _changes.add(const AuthState(AuthChangeEvent.signedOut, null));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late FakeConnectivity connectivity;
  late FakeDatabase database;
  late ShoppingRepository repository;
  late SyncQueueRepository queue;
  late UserIdentityService identity;
  late SyncService sync;
  late ShoppingListController controller;

  setUpAll(() => initializeDateFormatting('pt_BR', null));
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    connectivity = FakeConnectivity()..online = true;
    database = FakeDatabase(connectivity)..currentUserId = userId;
    repository = await ShoppingRepository.create();
    queue = await SyncQueueRepository.create();
  });

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 60));

  Set<String> names() => {for (final l in controller.shoppingLists) l.name};

  group('Controller', () {
    Future<void> open(String? user) async {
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
      await sync.initialize();
      await controller.initialize();
    }

    Future<void> signIn(String? user) async {
      database.currentUserId = user;
      identity.updateAuthenticatedUserId(user);
      controller.setSupabaseContext(database, user);
      await controller.reloadIfOwnerChanged();
      await settle();
    }

    tearDown(() => sync.dispose());

    /// Visitante com uma lista em uso, uma compra e a lista padrão vazia.
    Future<void> useAsGuest() async {
      await open(null);
      final list = await controller.addShoppingList('Feira');
      await controller.setActiveList(list.id);
      final category = await controller.addCategory('Frutas');
      await controller.addItem('Banana', category.id);
      await controller.addItem('Sal', null);
      await controller.toggleFavorite(list.id);
      final bought = await controller.addShoppingList('Comprada');
      await controller.setActiveList(bought.id);
      await controller.addItem('Café', null);
      await controller.finalizeList(
        bought.id,
        location: 'Mercado',
        date: DateTime(2026, 12, 28),
        totalSpent: 12.34,
      );
    }

    test('Levar passa tudo para a conta e envia uma única vez', () async {
      await useAsGuest();
      expect(controller.guestLists, isEmpty);
      expect(database.lists, isEmpty);

      await signIn(userId);
      expect(controller.shoppingLists, isEmpty);
      expect(controller.shouldAskAboutGuestLists, true);

      expect(await controller.importGuestLists(), 2);
      expect(controller.shouldAskAboutGuestLists, false);
      expect(names(), {'Feira', 'Comprada'});
      expect(controller.activeList, isNotNull);
      await settle();

      expect(await queue.loadQueue(), isEmpty);
      expect(database.lists.values.map((l) => l['nome']).toSet(), {
        'Feira',
        'Comprada',
      });
      expect(database.items, hasLength(3));
      expect(database.history.values.single['valor'], 1234);

      // A leitura da nuvem mantém tudo, e nada é enviado de novo
      final requests = database.requests;
      expect(await controller.refreshFromCloud(), CloudRefreshResult.updated);
      await settle();
      expect(database.requests, requests);
      expect(names(), {'Feira', 'Comprada'});
      final list = controller.activeLists.single;
      expect(list.isFavorite, true);
      await controller.setActiveList(list.id);
      expect(controller.allItems.map((i) => i.name).toSet(), {'Banana', 'Sal'});
      expect(controller.completedLists.single.totalSpent, 12.34);
      expect(await controller.importGuestLists(), 0);

      // Só a lista padrão, nunca usada, continua com o visitante
      await signIn(null);
      expect(names(), {'Lista de compras 1'});
      await signIn(otherUser);
      expect(controller.guestLists, isEmpty);
    });

    test('Recusar mantém as listas com o visitante e não repete', () async {
      await useAsGuest();
      await signIn(userId);
      await controller.declineGuestLists();
      expect(controller.shouldAskAboutGuestLists, false);
      expect(controller.guestLists, hasLength(2));
      expect(database.requests, 0);

      await signIn(null);
      expect(names(), {'Lista de compras 1', 'Feira', 'Comprada'});
      await signIn(userId);
      expect(controller.shouldAskAboutGuestLists, false);
      // Outra conta ainda não respondeu
      await signIn(otherUser);
      expect(controller.shouldAskAboutGuestLists, true);
      // Continua possível pelo menu
      await signIn(userId);
      expect(await controller.importGuestLists(), 2);
      expect(names(), {'Feira', 'Comprada'});
    });

    test('Offline: as listas aparecem na hora e são enviadas depois', () async {
      await useAsGuest();
      connectivity.online = false;
      await signIn(userId);
      expect(await controller.importGuestLists(), 2);
      expect(names(), {'Feira', 'Comprada'});
      expect(database.lists, isEmpty);

      sync.dispose();
      await open(userId); // app fechado e aberto antes de reconectar
      expect(names(), {'Feira', 'Comprada'});
      connectivity.reconnect();
      await settle();
      expect(database.items, hasLength(3));
      expect(database.history, hasLength(1));
      await controller.refreshFromCloud();
      expect(names(), {'Feira', 'Comprada'});
    });

    test('Levar durante uma leitura da nuvem não perde as listas', () async {
      await useAsGuest();
      Future<int?>? import;
      database.onFetch = () async {
        import ??= controller.importGuestLists();
      };
      await signIn(userId);
      expect(await import, 2);
      await controller.refreshFromCloud();
      await settle();
      expect(names(), {'Feira', 'Comprada'});
      expect(database.items, hasLength(3));
      expect(await queue.loadQueue(), isEmpty);
    });

    test('Criar uma lista enquanto as outras são levadas', () async {
      await useAsGuest();
      await signIn(userId);
      await Future.wait([
        controller.importGuestLists(),
        for (final name in ['A', 'B', 'C']) controller.addShoppingList(name),
      ]);
      await settle();
      const expected = {'Feira', 'Comprada', 'A', 'B', 'C'};
      expect(names(), expected);
      expect({
        for (final l in await repository.loadShoppingLists(userId)) l.name,
      }, expected);
      expect(database.lists, hasLength(5));
    });

    test('App fechado no meio: levar de novo não duplica', () async {
      await useAsGuest();
      final before = {
        for (final k in repository.prefs.getKeys()) k: repository.prefs.get(k),
      };
      await signIn(userId);
      await controller.importGuestLists();
      await settle();
      // As operações foram enviadas, mas a troca de dono não foi salva
      await repository.prefs.setString(
        'shopping_lists',
        before['shopping_lists']! as String,
      );
      sync.dispose();
      await open(userId);
      await settle();
      expect(names(), {'Feira', 'Comprada'});

      await controller.importGuestLists();
      await settle();
      expect(names(), {'Feira', 'Comprada'});
      expect(controller.shoppingLists, hasLength(2));
      expect(controller.guestLists, isEmpty);
      expect(database.lists, hasLength(2));
      expect(database.items, hasLength(3));
      expect(database.history, hasLength(1));
    });

    test('Sem nada criado, não pergunta', () async {
      await open(null);
      await signIn(userId);
      expect(controller.guestLists, isEmpty);
      expect(controller.shouldAskAboutGuestLists, false);
    });
  });

  group('Tela', () {
    late _FakeAuth auth;

    Future<void> openApp(WidgetTester tester, Widget home) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      connectivity.online = false;
      auth = _FakeAuth();
      identity = UserIdentityService();
      await identity.initialize();
      await tester.pumpWidget(
        MultiProvider(
          providers: buildAppProviders(
            repository: repository,
            syncQueueRepository: queue,
            userIdentityService: identity,
            authRepository: auth,
            supabaseListService: database,
            connectivity: connectivity,
          ),
          child: MaterialApp(home: home),
        ),
      );
      await tester.pumpAndSettle();
      controller = tester
          .element(find.byWidget(home))
          .read<ShoppingListController>();
      await controller.addItem('Banana', null);
    }

    const question = 'Levar suas listas para a conta?';

    testWidgets('Pergunta ao entrar e leva as listas', (tester) async {
      await openApp(tester, const MainScreen());
      expect(find.text(question), findsNothing);

      auth.signInAs(userId);
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
      expect(find.textContaining('Há 1 lista criada'), findsOneWidget);

      await tester.tap(find.text('Levar lista'));
      await tester.pumpAndSettle();
      expect(find.text(question), findsNothing);
      expect(find.text('1 lista agora está na sua conta.'), findsOneWidget);
      expect(controller.shoppingLists, hasLength(1));
      expect(controller.allItems.single.name, 'Banana');
    });

    testWidgets('Tela inicial aberta duas vezes pergunta uma vez', (
      tester,
    ) async {
      await openApp(tester, const MainScreen());
      auth.signInAs(userId);
      await tester.pump();
      for (var i = 0; i < 2; i++) {
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .pushAndRemoveUntil(
              MaterialPageRoute(builder: (_) => const MainScreen()),
              (_) => false,
            );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
      await tester.tap(find.text('Agora não'));
      await tester.pumpAndSettle();
      expect(find.text(question), findsNothing);
      expect(controller.shoppingLists, isEmpty);
    });

    testWidgets('Opção nas configurações leva depois', (tester) async {
      await openApp(tester, const SettingsScreen());
      const option = 'Levar listas para a conta';
      expect(find.text(option), findsNothing);
      auth.signInAs(userId);
      await tester.pumpAndSettle();
      await controller.declineGuestLists();

      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Levar lista'));
      await tester.pumpAndSettle();
      expect(find.text(option), findsNothing);
      expect(controller.shoppingLists, hasLength(1));
    });
  });
}
