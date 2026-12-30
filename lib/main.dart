import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'features/shopping_list/data/local_id_migration.dart';
import 'features/shopping_list/data/shopping_repository.dart';
import 'features/shopping_list/data/sync_queue_repository.dart';
import 'app_providers.dart';
import 'features/auth/widgets/auth_link_listener.dart';
import 'features/splash/screens/splash_screen.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_controller.dart';
import 'core/services/user_identity_service.dart';
import 'core/widgets/sync_on_resume.dart';
//import 'package:google_fonts/google_fonts.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Global scaffold messenger key to centralize SnackBar presentation
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: ".env");

  await Supabase.initialize(
    url: dotenv.env['SUPABASE_URL'] ?? '',
    anonKey: dotenv.env['SUPABASE_ANON_KEY'] ?? '',
  );

  // Inicializa o repositório
  final repository = await ShoppingRepository.create();
  // Inicializa o repositório de sincronização
  final syncQueueRepository = await SyncQueueRepository.create();
  // Converte IDs de versões anteriores antes de carregar as listas
  await LocalIdMigration(repository, syncQueueRepository).run();
  // O ID do visitante precisa existir antes de as listas serem carregadas
  final userIdentityService = UserIdentityService();
  await userIdentityService.initialize();
  // Inicializa formatação de data para pt_BR

  await initializeDateFormatting('pt_BR', null);

  runApp(
    MyApp(
      repository: repository,
      syncQueueRepository: syncQueueRepository,
      userIdentityService: userIdentityService,
    ),
  );
}

class MyApp extends StatelessWidget {
  final ShoppingRepository repository;
  final SyncQueueRepository syncQueueRepository;
  final UserIdentityService userIdentityService;

  const MyApp({
    super.key,
    required this.repository,
    required this.syncQueueRepository,
    required this.userIdentityService,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: buildAppProviders(
        repository: repository,
        syncQueueRepository: syncQueueRepository,
        userIdentityService: userIdentityService,
      ),
      child: AuthLinkListener(
        navigatorKey: navigatorKey,
        messengerKey: scaffoldMessengerKey,
        child: SyncOnResume(
          child: Consumer<ThemeController>(
            builder: (context, themeController, child) {
              return MaterialApp(
                title: 'Lista de Compras',
                navigatorKey: navigatorKey,
                scaffoldMessengerKey: scaffoldMessengerKey,
                theme: AppTheme.light,
                darkTheme: AppTheme.dark,
                themeMode: themeController.themeMode,
                // Traduz o que vem do sistema, como o calendário
                locale: const Locale('pt', 'BR'),
                supportedLocales: const [Locale('pt', 'BR')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                debugShowCheckedModeBanner: false,
                builder: (context, child) {
                  return AnimatedTheme(
                    data: themeController.themeMode == ThemeMode.dark
                        ? AppTheme.dark
                        : AppTheme.light,
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeInOut,
                    child: child!,
                  );
                },
                home: const SplashScreen(),
              );
            },
          ),
        ),
      ),
    );
  }
}
