import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import 'core/services/sync_service.dart';
import 'core/services/user_identity_service.dart';
import 'core/theme/theme_controller.dart';
import 'features/auth/data/auth_repository.dart';
import 'features/auth/state/auth_controller.dart';
import 'features/shopping_list/data/shopping_repository.dart';
import 'features/shopping_list/data/sync_queue_repository.dart';
import 'features/shopping_list/services/supabase_list_service.dart';
import 'features/shopping_list/state/search_controller.dart' as search;
import 'features/shopping_list/state/shopping_list_controller.dart';

/// Monta as dependências do app.
///
/// [userIdentityService] já deve estar inicializado, para que o dono das listas
/// seja conhecido antes do primeiro carregamento. Os parâmetros opcionais
/// permitem substituir serviços externos nos testes.
List<SingleChildWidget> buildAppProviders({
  required ShoppingRepository repository,
  required SyncQueueRepository syncQueueRepository,
  required UserIdentityService userIdentityService,
  AuthRepository? authRepository,
  SupabaseListService? supabaseListService,
  Connectivity? connectivity,
}) {
  assert(userIdentityService.isInitialized);

  return [
    Provider(create: (_) => authRepository ?? AuthRepository()),
    ChangeNotifierProvider(
      create: (context) => AuthController(context.read<AuthRepository>()),
    ),
    // Plain (non-notifying) service — just holds the Supabase client handle
    Provider(create: (_) => supabaseListService ?? SupabaseListService()),
    // Sync queue repository for offline-to-online sync
    Provider(create: (_) => syncQueueRepository),
    // Sync service for offline-to-online sync
    ChangeNotifierProvider(
      create: (context) => SyncService(
        queueRepo: context.read<SyncQueueRepository>(),
        supabaseService: context.read<SupabaseListService>(),
        connectivity: connectivity,
      ),
    ),
    ChangeNotifierProxyProvider<AuthController, UserIdentityService>(
      create: (_) => userIdentityService,
      update: (context, auth, userIdentity) {
        // Update user identity when auth state changes
        userIdentity!.updateAuthenticatedUserId(auth.user?.id);
        return userIdentity;
      },
    ),
    // Não depende do SyncService: ele notifica a cada operação da fila, e isso
    // não deve recarregar as listas.
    ChangeNotifierProxyProvider2<
      UserIdentityService,
      AuthController,
      ShoppingListController
    >(
      create: (context) {
        final syncService = context.read<SyncService>();
        final controller = ShoppingListController(
          repository,
          context.read<UserIdentityService>(),
        );

        // Wire Supabase context for initial auth state
        controller.setSupabaseContext(
          context.read<SupabaseListService>(),
          context.read<AuthController>().user?.id,
        );
        controller.setSyncService(syncService);
        syncService.initialize();

        controller.initialize(); // Carrega dados salvos
        return controller;
      },
      update: (context, userIdentity, auth, shopping) {
        // Keep Supabase context in sync on every auth/identity change
        shopping!.setSupabaseContext(
          context.read<SupabaseListService>(),
          auth.user?.id,
        );
        // Reload shopping lists when user identity changes (login/logout)
        shopping.reloadIfOwnerChanged();
        return shopping;
      },
    ),
    ChangeNotifierProvider(create: (_) => ThemeController()),
    ChangeNotifierProxyProvider<
      ShoppingListController,
      search.SearchController
    >(
      create: (context) => search.SearchController(
        context.read<ShoppingListController>(),
        repository.prefs,
      ),
      update: (context, shopping, search) => search!,
    ),
  ];
}
