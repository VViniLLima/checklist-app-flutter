import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/auth_repository.dart';

/// O que aconteceu depois de um cadastro aceito pelo servidor.
enum SignUpResult { signedIn, confirmEmail, alreadyRegistered }

class AuthController extends ChangeNotifier {
  /// Endereço que abre o app. Precisa estar nas Redirect URLs do Supabase e no
  /// AndroidManifest.
  static const _appLink = 'io.checklist.app://login-callback/';

  final AuthRepository _repository;

  User? _user;
  bool _isLoading = false;

  AuthController(this._repository) {
    _user = _repository.currentUser;
    _repository.authStateChanges.listen((data) {
      _user = data.session?.user;
      notifyListeners();
    }, onError: (Object e) => debugPrint('Erro de autenticação: $e'));
  }

  User? get user => _user;
  bool get isAuthenticated => _user != null;
  bool get isLoading => _isLoading;

  String? get userName =>
      _repository.getUserName() ?? _user?.userMetadata?['full_name'] as String?;

  /// Se a conta conectada também entra pelo Google.
  bool get usesGoogle {
    final metadata = _user?.appMetadata;
    final providers = metadata?['providers'];
    return metadata?['provider'] == 'google' ||
        providers is List && providers.contains('google');
  }

  String? get userEmail => _user?.email;
  String? get userAvatarUrl => _user?.userMetadata?['avatar_url'] as String?;

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  Future<SignUpResult> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    _setLoading(true);
    try {
      final response = await _repository.signUp(
        email: email,
        password: password,
        name: name,
        emailRedirectTo: _appLink,
      );
      if (response.session != null) return SignUpResult.signedIn;
      // Com a confirmação de e-mail ligada, o Supabase não dá erro para um
      // e-mail já cadastrado: devolve um usuário sem identidades
      return response.user?.identities?.isEmpty ?? false
          ? SignUpResult.alreadyRegistered
          : SignUpResult.confirmEmail;
    } finally {
      _setLoading(false);
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    _setLoading(true);
    try {
      await _repository.signIn(email: email, password: password);
    } finally {
      _setLoading(false);
    }
  }

  Future<void> signInWithGoogle() async {
    // Note: The actual redirect and session handling will be managed by Supabase.
    await _repository.signInWithGoogle(redirectTo: _appLink);
  }

  /// Envia por e-mail o link para criar uma nova senha.
  Future<void> requestPasswordReset(String email) async {
    _setLoading(true);
    try {
      await _repository.resetPassword(email, redirectTo: _appLink);
    } finally {
      _setLoading(false);
    }
  }

  Future<void> signOut() async {
    _setLoading(true);
    try {
      await _repository.signOut();
    } finally {
      _setLoading(false);
    }
  }

  Future<void> updateProfile({
    String? email,
    String? password,
    String? name,
  }) async {
    _setLoading(true);
    try {
      final response = await _repository.updateUser(
        email: email,
        password: password,
        name: name,
      );
      if (response.user != null) {
        _user = response.user;
      }
    } finally {
      _setLoading(false);
    }
  }
}
