import 'package:checklist_app/app_providers.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/about/screens/about_screen.dart';
import 'package:checklist_app/features/about/screens/privacy_screen.dart';
import 'package:checklist_app/features/auth/data/auth_repository.dart';
import 'package:checklist_app/features/auth/widgets/login_bottom_sheet.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/screens/finalize_list_screen.dart';
import 'package:checklist_app/features/shopping_list/screens/main_screen.dart';
import 'package:checklist_app/features/shopping_list/screens/settings_screen.dart';
import 'package:checklist_app/features/shopping_list/screens/shopping_list_screen.dart';
import 'package:checklist_app/features/shopping_list/state/shopping_list_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState, User;

import 'helpers/fakes.dart';

class _FakeAuth implements AuthRepository {
  @override
  User? currentUser;

  @override
  Stream<AuthState> get authStateChanges => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Todo botão visível faz algo e todo texto está em português.
void main() {
  late ShoppingListController controller;

  setUpAll(() => initializeDateFormatting('pt_BR', null));
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Organiza',
      packageName: 'app',
      version: '1.2.3',
      buildNumber: '9',
      buildSignature: '',
    );
  });

  Future<void> open(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final connectivity = FakeConnectivity();
    final identity = UserIdentityService();
    await identity.initialize();
    await tester.pumpWidget(
      MultiProvider(
        providers: buildAppProviders(
          repository: await ShoppingRepository.create(),
          syncQueueRepository: await SyncQueueRepository.create(),
          userIdentityService: identity,
          authRepository: _FakeAuth(),
          supabaseListService: FakeDatabase(connectivity),
          connectivity: connectivity,
        ),
        child: MaterialApp(
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller = tester
        .element(find.byWidget(home))
        .read<ShoppingListController>();
  }

  testWidgets('Tela inicial sem inglês nem envio do plano alimentar', (
    tester,
  ) async {
    await open(tester, const MainScreen());
    expect(find.text('Início'), findsOneWidget);
    expect(find.text('Listas'), findsOneWidget);
    expect(find.text('Home'), findsNothing);
    expect(find.textContaining('upload'), findsNothing);
  });

  testWidgets('Menu do item em português', (tester) async {
    await open(tester, const ShoppingListScreen());
    await controller.addItem('Banana', null);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Banana'));
    await tester.pumpAndSettle();
    for (final label in ['Editar', 'Mover', 'Copiar', 'Excluir']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('Configurações: só opções que funcionam', (tester) async {
    await open(tester, const SettingsScreen());
    for (final label in ['Pagamento', 'Notificações', 'Central de ajuda']) {
      expect(find.text(label), findsNothing);
    }

    await tester.tap(find.text('Sobre o app'));
    await tester.pumpAndSettle();
    expect(find.byType(AboutScreen), findsOneWidget);
    expect(find.text('Versão 1.2.3'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Privacidade'));
    await tester.pumpAndSettle();
    expect(find.byType(PrivacyScreen), findsOneWidget);
  });

  testWidgets('Login leva ao cadastro, e o cadastro à Privacidade', (
    tester,
  ) async {
    await open(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showLoginBottomSheet(context),
            child: const Text('Abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Google'), findsOneWidget);
    for (final label in ['Apple', 'Lembrar-me', 'Esqueceu a senha?']) {
      expect(find.text(label), findsNothing);
    }

    await tester.tap(find.text('Cadastre-se'));
    await tester.pumpAndSettle();
    expect(find.text('Criar conta'), findsWidgets);
    expect(find.text('Google'), findsNothing);
    expect(find.textContaining('Termos de Uso'), findsNothing);

    final consent = tester.widget<RichText>(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains('Li e concordo'),
      ),
    );
    consent.text.visitChildren((span) {
      if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
        (span.recognizer! as TapGestureRecognizer).onTap!();
      }
      return true;
    });
    await tester.pumpAndSettle();
    expect(find.byType(PrivacyScreen), findsOneWidget);
  });

  testWidgets('Data da compra e calendário em português', (tester) async {
    await open(tester, const FinalizeListScreen());
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final date = find.text('${two(now.day)}/${two(now.month)}/${now.year}');
    expect(date, findsOneWidget);
    await tester.tap(date);
    await tester.pumpAndSettle();
    expect(find.text('Cancelar'), findsWidgets);
    expect(find.text('Cancel'), findsNothing);
  });
}
