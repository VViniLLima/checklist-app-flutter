import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthState;

import '../data/auth_repository.dart';
import '../screens/new_password_screen.dart';
import '../state/auth_controller.dart';
import '../utils/auth_messages.dart';

/// Trata os links abertos no app, em qualquer tela: abre a criação da nova
/// senha e avisa quando o link ou o login com Google falha.
class AuthLinkListener extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final Widget child;

  const AuthLinkListener({
    super.key,
    required this.navigatorKey,
    required this.messengerKey,
    required this.child,
  });

  @override
  State<AuthLinkListener> createState() => _AuthLinkListenerState();
}

class _AuthLinkListenerState extends State<AuthLinkListener> {
  late final StreamSubscription<AuthState> _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = context.read<AuthRepository>().authStateChanges.listen(
      _onChange,
      onError: _onError,
    );
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }

  void _onChange(AuthState state) {
    if (state.event != AuthChangeEvent.passwordRecovery) return;
    // O link pode ter aberto o app: espera a primeira tela existir
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const NewPasswordScreen()),
        (_) => false,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onError(Object error) {
    if (!mounted) return;
    // Conectado e offline, a sessão falha ao renovar em segundo plano e tenta
    // de novo sozinha: não há o que avisar
    final isSignedIn = context.read<AuthController>().isAuthenticated;
    if (isSignedIn && !isAuthLinkError(error)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.messengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text(describeAuthError(error)),
          duration: const Duration(seconds: 8),
        ),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
