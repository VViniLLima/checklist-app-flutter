import 'dart:io';
import 'dart:math';

import 'package:checklist_app/app_providers.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/core/theme/app_colors.dart';
import 'package:checklist_app/core/theme/app_theme.dart';
import 'package:checklist_app/features/about/screens/about_screen.dart';
import 'package:checklist_app/features/about/screens/privacy_screen.dart';
import 'package:checklist_app/features/auth/data/auth_repository.dart';
import 'package:checklist_app/features/auth/screens/new_password_screen.dart';
import 'package:checklist_app/features/auth/widgets/forgot_password_sheet.dart';
import 'package:checklist_app/features/auth/widgets/login_bottom_sheet.dart';
import 'package:checklist_app/features/auth/widgets/signup_bottom_sheet.dart';
import 'package:checklist_app/features/profile/screens/edit_profile_screen.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/models/item_sort.dart';
import 'package:checklist_app/features/shopping_list/screens/finalize_list_screen.dart';
import 'package:checklist_app/features/shopping_list/screens/history_list_detail_screen.dart';
import 'package:checklist_app/features/shopping_list/screens/main_screen.dart';
import 'package:checklist_app/features/shopping_list/screens/settings_screen.dart';
import 'package:checklist_app/features/shopping_list/screens/shopping_list_screen.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:checklist_app/features/shopping_list/widgets/sync_details_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState, User;

import 'helpers/fakes.dart';

const userId = '11111111-1111-4111-8111-111111111111';

class _FakeAuth implements AuthRepository {
  @override
  User? currentUser = const User(
    id: userId,
    appMetadata: {},
    userMetadata: {},
    aud: 'authenticated',
    email: 'ana@teste.com',
    createdAt: '2026-01-01T00:00:00Z',
  );
  @override
  Stream<AuthState> get authStateChanges => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

typedef Step = Future<void> Function(WidgetTester tester);

void main() {
  late ShoppingListController controller;
  late FakeDatabase database;

  setUpAll(() async {
    await initializeDateFormatting('pt_BR', null);
    // A fonte padrão dos testes é bem mais larga que a do app
    Future<void> load(String family, Iterable<String> paths) async {
      final loader = FontLoader(family);
      for (final path in paths) {
        loader.addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
        );
      }
      await loader.load();
    }

    for (final n in [1, 2, 3]) {
      await load('BwHelderW$n', [
        for (final w in ['Light', 'Regular', 'Medium', 'Bold'])
          'assets/fonts/BwHelder-W$n$w.otf',
      ]);
    }
  });

  Future<void> open(
    WidgetTester tester,
    Widget Function() home, {
    required bool dark,
    required double scale,
  }) async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Organiza',
      packageName: 'app',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    tester.view.physicalSize = const Size(720, 1520);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final connectivity = FakeConnectivity()..online = true;
    database = FakeDatabase(connectivity)..currentUserId = userId;
    final identity = UserIdentityService();
    await identity.initialize();
    await tester.pumpWidget(
      MultiProvider(
        providers: buildAppProviders(
          repository: await ShoppingRepository.create(),
          syncQueueRepository: await SyncQueueRepository.create(),
          userIdentityService: identity,
          authRepository: _FakeAuth(),
          supabaseListService: database,
          connectivity: connectivity,
        ),
        child: MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => home())),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller = tester
        .element(find.text('Abrir'))
        .read<ShoppingListController>();

    while (controller.isLoading || controller.isRefreshing) {
      await tester.pump(const Duration(milliseconds: 10));
    }

    // Uma compra feita e uma lista em uso
    final bought = await controller.addShoppingList('Compras de novembro');
    await controller.setActiveList(bought.id);
    await controller.addItem('Café torrado', null, priceValue: 25);
    await controller.toggleItemCheck(controller.allItems.single.id);
    await controller.finalizeList(
      bought.id,
      location: 'Supermercado Central',
      date: DateTime.now(),
      totalSpent: 1234.56,
    );
    final list = await controller.addShoppingList('Compras do mês da família');
    await controller.setActiveList(list.id);
    final category = await controller.addCategory('Hortifruti');
    await controller.addItem(
      'Banana prata orgânica',
      category.id,
      quantityValue: 1.5,
      quantityUnit: 'kg',
      priceValue: 1234.5,
      priceUnit: 'kg',
      totalValue: 1851.75,
    );
    await controller.addItem('Arroz', null);
    await controller.addItem('Feijão', null);
    await controller.toggleItemCheck(controller.allItems.last.id);
    await controller.setItemSort(ItemSort.manual);
    await controller.toggleFavorite(list.id);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
  }

  Step tap(Finder finder) => (tester) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  };
  Widget sheet(void Function(BuildContext) show) => Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () => show(context),
        child: const Text('Mostrar'),
      ),
    ),
  );
  final show = tap(find.text('Mostrar'));

  final screens = <String, (Widget Function(), List<Step>)>{
    'inicial': (() => const MainScreen(), []),
    'listas': (() => const MainScreen(), [tap(find.text('Listas'))]),
    'busca': (() => const MainScreen(), [tap(find.text('Buscar'))]),
    'histórico': (() => const MainScreen(), [tap(find.text('Histórico'))]),
    'lista': (() => const ShoppingListScreen(), []),
    'adicionar': (
      () => const ShoppingListScreen(),
      [
        tap(find.byTooltip('Adicionar item').first),
        tap(find.text('Mais detalhes')),
      ],
    ),
    'editar': (() => const ShoppingListScreen(), [tap(find.text('Arroz'))]),
    'menu do item': (
      () => const ShoppingListScreen(),
      [tap(find.byTooltip('Ações do item').first)],
    ),
    'ordenar': (
      () => const ShoppingListScreen(),
      [tap(find.byTooltip('Ordenar itens'))],
    ),
    'finalizar': (() => const FinalizeListScreen(), []),
    'compra': (
      () =>
          HistoryListDetailScreen(listId: controller.completedLists.single.id),
      [],
    ),
    'configurações': (() => const SettingsScreen(), []),
    'perfil': (() => const EditProfileScreen(), []),
    'sobre': (() => const AboutScreen(), []),
    'privacidade': (() => const PrivacyScreen(), []),
    'nova senha': (() => const NewPasswordScreen(), []),
    'login': (() => sheet(showLoginBottomSheet), [show]),
    'cadastro': (() => sheet(showSignupBottomSheet), [show]),
    'recuperar senha': (() => sheet(showForgotPasswordSheet), [show]),
    'sincronização': (
      () => sheet(showSyncDetails),
      [
        (tester) async {
          database.refusedNames.add('Ruim');
          await controller.addItem('Ruim', null);
          await tester.pumpAndSettle();
        },
        show,
      ],
    ),
  };

  for (final MapEntry(key: name, value: (home, steps)) in screens.entries) {
    for (final (dark, scale) in [(false, 1.0), (true, 1.0), (false, 2.0)]) {
      testWidgets('$name ${dark ? 'escuro' : 'claro'} ${scale}x', (
        tester,
      ) async {
        final problems = <String>[];
        final previous = FlutterError.onError;
        FlutterError.onError = (details) {
          final where = RegExp(
            r'lib/[\w/]+\.dart:\d+',
          ).firstMatch(details.toString())?.group(0);
          problems.add(
            '${details.exceptionAsString().split('\n').first} $where',
          );
        };
        final handle = tester.ensureSemantics();
        try {
          await open(tester, home, dark: dark, scale: scale);
          for (final step in steps) {
            await step(tester);
          }
          for (final guideline in [
            if (scale == 1) androidTapTargetGuideline,
            if (scale == 1) labeledTapTargetGuideline,
          ]) {
            final result = await guideline.evaluate(tester);
            if (!result.passed) problems.add(result.reason ?? '');
          }
        } catch (e) {
          problems.add('$e');
        } finally {
          FlutterError.onError = previous;
          handle.dispose();
        }
        expect(problems, isEmpty);
      });
    }
  }

  // O textContrastGuideline mede os pixels e, com a fonte fina do app, acusa
  // cores que têm contraste suficiente. Aqui vale o cálculo sobre as cores.
  test('Cores do tema têm contraste para texto', () {
    double contrast(Color a, Color b) {
      final (la, lb) = (a.computeLuminance(), b.computeLuminance());
      return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final c = theme.colorScheme;
      final pairs = {
        'texto': (c.onSurface, c.surface),
        'texto no fundo': (c.onSurface, theme.scaffoldBackgroundColor),
        'secundário': (c.onSurfaceVariant, c.surface),
        'secundário no fundo': (
          c.onSurfaceVariant,
          theme.scaffoldBackgroundColor,
        ),
        'botão principal': (c.onPrimary, c.primary),
        'botão de destaque': (c.onSecondary, c.secondary),
        'erro': (c.error, c.surface),
        'erro no fundo': (c.error, theme.scaffoldBackgroundColor),
        'botão de erro': (c.onError, c.error),
        'destaque': (c.primary, c.surface),
        'quadro': (c.onPrimaryContainer, c.primaryContainer),
        'ícone no quadro': (c.primary, c.primaryContainer),
        'cartão': (Colors.white, AppColors.primary),
      };
      for (final MapEntry(key: name, value: (text, background))
          in pairs.entries) {
        expect(
          contrast(text, background),
          greaterThanOrEqualTo(4.5),
          reason: '$name, tema ${theme.brightness.name}',
        );
      }
    }
  });
}
