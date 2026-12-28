import 'dart:async';
import 'dart:convert';

import 'package:checklist_app/app_providers.dart';
import 'package:checklist_app/core/services/sync_service.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/core/widgets/sync_on_resume.dart';
import 'package:checklist_app/features/auth/data/auth_repository.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/models/pending_operation.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_item.dart';
import 'package:checklist_app/features/shopping_list/models/shopping_list.dart';
import 'package:checklist_app/features/shopping_list/services/supabase_list_service.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthState, Session, User;

import 'helpers/fakes.dart';

class _OfflineConnectivity implements Connectivity {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    ConnectivityResult.none,
  ];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      const Stream.empty();
}

class _FakeAuthRepository implements AuthRepository {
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

  void signOutUser() {
    currentUser = null;
    _changes.add(const AuthState(AuthChangeEvent.signedOut, null));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeSupabaseListService implements SupabaseListService {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw Exception('sem conexão');
}

void main() {
  late ShoppingRepository repository;
  late _FakeAuthRepository auth;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _FakeAuthRepository();
  });

  /// Abre o app com a mesma ligação de dependências usada em produção.
  Future<BuildContext> openApp(
    WidgetTester tester, {
    Connectivity? connectivity,
    SupabaseListService? supabase,
  }) async {
    repository = await ShoppingRepository.create();
    final identity = UserIdentityService();
    await identity.initialize();
    final queue = await SyncQueueRepository.create();

    await tester.pumpWidget(
      MultiProvider(
        key: UniqueKey(),
        providers: buildAppProviders(
          repository: repository,
          syncQueueRepository: queue,
          userIdentityService: identity,
          authRepository: auth,
          supabaseListService: supabase ?? _FakeSupabaseListService(),
          connectivity: connectivity ?? _OfflineConnectivity(),
        ),
        child: SyncOnResume(
          child: Consumer<ShoppingListController>(
            builder: (_, _, _) => const SizedBox(key: Key('app')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.element(find.byKey(const Key('app')));
  }

  testWidgets('Visitante mantém uma única lista padrão ao reabrir', (
    tester,
  ) async {
    for (var i = 0; i < 3; i++) {
      final controller = (await openApp(tester)).read<ShoppingListController>();

      expect(controller.isLoading, false);
      expect(controller.shoppingLists.single.name, 'Lista de compras 1');
      expect(controller.shoppingLists.single.ownerId, startsWith('guest_'));
      expect(controller.activeList, isNotNull);
      expect(await repository.loadAllShoppingListsRaw(), hasLength(1));
    }
  });

  testWidgets('Itens do visitante continuam após reabrir', (tester) async {
    final controller = (await openApp(tester)).read<ShoppingListController>();
    await controller.addItem('Arroz', null);

    final reopened = (await openApp(tester)).read<ShoppingListController>();

    expect(reopened.allItems.single.name, 'Arroz');
  });

  testWidgets('Unifica listas repetidas já salvas sem perder itens', (
    tester,
  ) async {
    ShoppingList list(String id, String name) => ShoppingList(
      id: id,
      name: name,
      ownerId: 'guest_teste',
      createdAt: DateTime(2026),
      lastModifiedAt: DateTime(2026),
    );
    SharedPreferences.setMockInitialValues({
      'guest_owner_id': 'guest_teste',
      'active_shopping_list_id': 'list-1',
      'shopping_lists': jsonEncode([
        list('list-1', 'Feira').toJson(),
        list('list-2', 'Farmácia').toJson(),
        list('list-1', 'Lista de compras 1').toJson(),
        list('list-1', 'Lista de compras 1').toJson(),
      ]),
      'shopping_items_list-1': jsonEncode([
        ShoppingItem.create(id: 'item', name: 'Banana').toJson(),
      ]),
    });

    final controller = (await openApp(tester)).read<ShoppingListController>();

    expect(controller.shoppingLists.map((l) => l.name), ['Feira', 'Farmácia']);
    expect(controller.activeList?.name, 'Feira');
    expect(controller.allItems.single.name, 'Banana');
  });

  testWidgets('Operação de sincronização não recarrega as listas', (
    tester,
  ) async {
    final context = await openApp(tester);
    final controller = context.read<ShoppingListController>();
    var loads = 0;
    controller.addListener(() {
      if (controller.isLoading) loads++;
    });

    await context.read<SyncService>().enqueue(
      PendingOperation(
        id: 'op',
        type: PendingOperationType.renameList,
        payload: const {'listId': 'x', 'newName': 'y'},
        timestamp: DateTime(2026),
      ),
    );
    await tester.pumpAndSettle();

    expect(loads, 0);
  });

  testWidgets('Voltar ao app envia o que está pendente', (tester) async {
    auth.signInAs('usuario-1');
    final connectivity = FakeConnectivity();
    final database = FakeDatabase(connectivity)..currentUserId = 'usuario-1';
    final context = await openApp(
      tester,
      connectivity: connectivity,
      supabase: database,
    );
    await context.read<ShoppingListController>().addShoppingList('Feira');
    await tester.pumpAndSettle();
    expect(database.lists, isEmpty);

    connectivity.online = true;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();

    expect(database.lists, hasLength(1));
  });

  testWidgets('Login e logout trocam as listas exibidas', (tester) async {
    final controller = (await openApp(tester)).read<ShoppingListController>();
    await controller.renameShoppingList(controller.activeListId!, 'Visitante');

    auth.signInAs('usuario-1');
    await tester.pumpAndSettle();
    expect(controller.shoppingLists, isEmpty);
    expect(controller.activeList, isNull);

    await controller.addShoppingList('Da conta');
    auth.signOutUser();
    await tester.pumpAndSettle();
    expect(controller.shoppingLists.single.name, 'Visitante');

    auth.signInAs('usuario-1');
    await tester.pumpAndSettle();
    expect(controller.shoppingLists.single.name, 'Da conta');
  });

  testWidgets('Abrir já autenticado não usa a lista ativa do visitante', (
    tester,
  ) async {
    final guest = (await openApp(tester)).read<ShoppingListController>();
    await guest.addItem('Item do visitante', null);

    auth.signInAs('usuario-1');
    final controller = (await openApp(tester)).read<ShoppingListController>();

    expect(controller.allItems, isEmpty);
    expect(controller.activeList, isNull);
  });
}
