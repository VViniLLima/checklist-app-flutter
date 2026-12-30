import 'dart:async';
import 'dart:convert';

import 'package:checklist_app/app_providers.dart';
import 'package:checklist_app/core/services/user_identity_service.dart';
import 'package:checklist_app/features/auth/data/auth_repository.dart';
import 'package:checklist_app/features/auth/screens/new_password_screen.dart';
import 'package:checklist_app/features/auth/utils/auth_messages.dart';
import 'package:checklist_app/features/auth/widgets/auth_link_listener.dart';
import 'package:checklist_app/features/auth/widgets/login_bottom_sheet.dart';
import 'package:checklist_app/features/auth/widgets/signup_bottom_sheet.dart';
import 'package:checklist_app/features/shopping_list/data/shopping_repository.dart';
import 'package:checklist_app/features/shopping_list/data/sync_queue_repository.dart';
import 'package:checklist_app/features/shopping_list/screens/main_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'helpers/fakes.dart';

const _link = 'io.checklist.app://login-callback/';

User _user({
  List<UserIdentity>? identities,
  Map<String, dynamic> appMetadata = const {},
}) => User(
  id: '11111111-1111-4111-8111-111111111111',
  appMetadata: appMetadata,
  userMetadata: const {},
  aud: 'authenticated',
  email: 'ana@teste.com',
  createdAt: '2026-01-01T00:00:00Z',
  identities: identities,
);

class _FakeAuth implements AuthRepository {
  final changes = StreamController<AuthState>.broadcast();
  final calls = <String>[];

  /// Erro lançado pela próxima chamada.
  Object? error;
  AuthResponse signUpResponse = AuthResponse();

  @override
  User? currentUser;

  @override
  Stream<AuthState> get authStateChanges => changes.stream;

  Future<T> _call<T>(String call, T result) async {
    calls.add(call);
    if (error case final e?) throw e;
    return result;
  }

  void emit(AuthChangeEvent event, {User? user}) {
    currentUser = user ?? _user();
    changes.add(
      AuthState(
        event,
        Session(accessToken: 'x', tokenType: 'bearer', user: currentUser!),
      ),
    );
  }

  @override
  Future<AuthResponse> signIn({
    required String email,
    required String password,
  }) => _call('entrar $email', AuthResponse());

  @override
  Future<AuthResponse> signUp({
    required String email,
    required String password,
    required String name,
    String? emailRedirectTo,
  }) => _call('cadastrar $email $emailRedirectTo', signUpResponse);

  @override
  Future<void> resetPassword(String email, {required String redirectTo}) =>
      _call('recuperar $email $redirectTo', null);

  @override
  Future<void> signInWithGoogle({required String redirectTo}) =>
      _call('google', null);

  @override
  Future<UserResponse> updateUser({
    String? email,
    String? password,
    String? name,
  }) => _call('senha $password', UserResponse.fromJson(_user().toJson()));

  @override
  String? getUserName() => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Storage extends GotrueAsyncStorage {
  final values = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => values[key];
  @override
  Future<void> removeItem({required String key}) async => values.remove(key);
  @override
  Future<void> setItem({required String key, required String value}) async =>
      values[key] = value;
}

void main() {
  late _FakeAuth auth;

  setUpAll(() => initializeDateFormatting('pt_BR', null));
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _FakeAuth();
  });

  Future<void> open(
    WidgetTester tester, {
    Future<void> Function(BuildContext)? sheet,
  }) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final navigatorKey = GlobalKey<NavigatorState>();
    final messengerKey = GlobalKey<ScaffoldMessengerState>();
    final connectivity = FakeConnectivity();
    final identity = UserIdentityService();
    await identity.initialize();
    await tester.pumpWidget(
      MultiProvider(
        providers: buildAppProviders(
          repository: await ShoppingRepository.create(),
          syncQueueRepository: await SyncQueueRepository.create(),
          userIdentityService: identity,
          authRepository: auth,
          supabaseListService: FakeDatabase(connectivity),
          connectivity: connectivity,
        ),
        child: AuthLinkListener(
          navigatorKey: navigatorKey,
          messengerKey: messengerKey,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            scaffoldMessengerKey: messengerKey,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => sheet?.call(context),
                  child: const Text('Abrir'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (sheet != null) {
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
    }
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  testWidgets('Erro de login aparece no painel, em português', (tester) async {
    await open(tester, sheet: showLoginBottomSheet);
    auth.error = AuthApiException(
      'Invalid login credentials',
      statusCode: '400',
      code: 'invalid_credentials',
    );
    await tester.enterText(find.byType(TextFormField).first, 'ana@teste.com');
    await tester.enterText(find.byType(TextFormField).last, 'errada');
    await tap(tester, 'Entrar');
    expect(find.text('E-mail ou senha incorretos.'), findsOneWidget);
    expect(find.textContaining('Invalid'), findsNothing);
    expect(find.byType(LoginBottomSheet), findsOneWidget);
  });

  testWidgets('Esqueceu a senha: aproveita o e-mail e envia o link', (
    tester,
  ) async {
    await open(tester, sheet: showLoginBottomSheet);
    await tester.enterText(find.byType(TextFormField).first, 'ana@teste.com');
    await tap(tester, 'Esqueceu a senha?');

    auth.error = AuthApiException(
      'x',
      statusCode: '429',
      code: 'over_email_send_rate_limit',
    );
    await tap(tester, 'Enviar link');
    expect(find.textContaining('Muitos e-mails pedidos'), findsOneWidget);

    auth.error = null;
    await tap(tester, 'Enviar link');
    expect(auth.calls.last, 'recuperar ana@teste.com $_link');
    expect(find.text('Confira seu e-mail'), findsOneWidget);
    expect(find.textContaining('neste mesmo aparelho'), findsOneWidget);
  });

  Future<void> fillSignUp(WidgetTester tester) async {
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Ana');
    await tester.enterText(fields.at(1), 'ana@teste.com');
    await tester.enterText(fields.at(2), 'Senha123');
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
  }

  testWidgets('Cadastro que exige confirmação não abre o app', (tester) async {
    await open(tester, sheet: showSignupBottomSheet);
    auth.signUpResponse = AuthResponse(
      user: _user(
        identities: [
          const UserIdentity(
            id: '1',
            userId: '1',
            identityData: {},
            identityId: '1',
            provider: 'email',
            createdAt: '',
            lastSignInAt: '',
          ),
        ],
      ),
    );
    await fillSignUp(tester);
    await tap(tester, 'Criar conta');
    expect(auth.calls.last, 'cadastrar ana@teste.com $_link');
    expect(find.text('Confirme seu e-mail'), findsOneWidget);
    expect(find.byType(MainScreen), findsNothing);
  });

  testWidgets('E-mail já cadastrado avisa em vez de prometer um link', (
    tester,
  ) async {
    await open(tester, sheet: showSignupBottomSheet);
    auth.signUpResponse = AuthResponse(user: _user(identities: []));
    await fillSignUp(tester);
    await tap(tester, 'Criar conta');
    expect(find.textContaining('já tem uma conta. Toque'), findsOneWidget);
    expect(find.text('Confirme seu e-mail'), findsNothing);
  });

  testWidgets('Google no cadastro exige o aceite', (tester) async {
    await open(tester, sheet: showSignupBottomSheet);
    await tap(tester, 'Cadastrar com o Google');
    expect(find.textContaining('Marque que concorda'), findsOneWidget);
    expect(auth.calls, isEmpty);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tap(tester, 'Cadastrar com o Google');
    expect(auth.calls, ['google']);
  });

  testWidgets('Link de recuperação abre a nova senha e troca', (tester) async {
    await open(tester);
    auth.emit(AuthChangeEvent.passwordRecovery);
    await tester.pumpAndSettle();
    expect(find.byType(NewPasswordScreen), findsOneWidget);
    expect(find.textContaining('ana@teste.com'), findsOneWidget);
    expect(find.textContaining('Google'), findsNothing);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'Nova123');
    await tester.enterText(fields.last, 'Outra123');
    await tap(tester, 'Salvar senha');
    expect(find.text('As senhas não são iguais'), findsOneWidget);
    expect(auth.calls, isEmpty);

    await tester.enterText(fields.last, 'Nova123');
    auth.error = AuthApiException('x', code: 'same_password');
    await tap(tester, 'Salvar senha');
    expect(find.textContaining('precisa ser diferente'), findsOneWidget);

    auth.error = null;
    await tap(tester, 'Salvar senha');
    expect(auth.calls.last, 'senha Nova123');
    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.text('Senha alterada com sucesso!'), findsOneWidget);
  });

  testWidgets('Quem usa o Google sabe que a senha é opcional', (tester) async {
    await open(tester);
    auth.emit(
      AuthChangeEvent.passwordRecovery,
      user: _user(
        appMetadata: {
          'provider': 'google',
          'providers': ['google'],
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('criar uma senha é opcional'), findsOneWidget);
    await tap(tester, 'Continuar sem trocar');
    expect(find.byType(MainScreen), findsOneWidget);
    expect(auth.calls, isEmpty);
  });

  testWidgets('Link vencido avisa; falha em segundo plano, não', (
    tester,
  ) async {
    await open(tester);
    auth.emit(AuthChangeEvent.signedIn);
    await tester.pumpAndSettle();
    auth.changes.addError(AuthRetryableFetchException());
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    auth.changes.addError(
      const AuthException(
        'Email link is invalid or has expired',
        statusCode: 'otp_expired',
        code: 'access_denied',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('O link expirou'), findsOneWidget);
  });

  group('Com a biblioteca do Supabase', () {
    late _Storage storage;
    late GoTrueClient client;
    final requests = <http.Request>[];

    setUp(() {
      requests.clear();
      storage = _Storage();
      client = GoTrueClient(
        url: 'https://teste',
        autoRefreshToken: false,
        asyncStorage: storage,
        flowType: AuthFlowType.pkce,
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            request.url.path.endsWith('/token')
                ? jsonEncode({
                    'access_token':
                        'a.${base64Url.encode(utf8.encode('{}'))}.c',
                    'token_type': 'bearer',
                    'expires_in': 3600,
                    'refresh_token': 'r',
                    'user': _user().toJson(),
                  })
                : '{}',
            200,
          );
        }),
      );
    });
    tearDown(() => client.dispose());

    test('O link de recuperação gera o evento esperado', () async {
      final events = <AuthChangeEvent>[];
      client.onAuthStateChange.listen((s) => events.add(s.event));
      await client.resetPasswordForEmail('ana@teste.com', redirectTo: _link);
      expect(requests.single.url.queryParameters['redirect_to'], _link);

      await client.getSessionFromUrl(Uri.parse('$_link?code=abc'));
      await pumpEventQueue();
      expect(events, contains(AuthChangeEvent.passwordRecovery));
      expect(events, isNot(contains(AuthChangeEvent.signedIn)));
    });

    test('Links com erro têm mensagem clara', () async {
      Future<String> messageFor(String query) async {
        try {
          await client.getSessionFromUrl(Uri.parse('$_link$query'));
        } catch (e) {
          expect(isAuthLinkError(e), true);
          return describeAuthError(e);
        }
        fail('deveria falhar');
      }

      expect(await messageFor('?code=abc'), contains('no mesmo aparelho'));
      expect(
        await messageFor(
          '?error=access_denied&error_code=otp_expired&error_description=x'
          '#error=access_denied&error_code=otp_expired&error_description=x',
        ),
        contains('O link expirou'),
      );
    });
  });
}
