import 'dart:async';

import 'package:checklist_app/features/auth/data/auth_repository.dart';
import 'package:checklist_app/features/auth/state/auth_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuthRepository implements AuthRepository {
  final changes = StreamController<AuthState>.broadcast();

  @override
  User? get currentUser => null;

  @override
  Stream<AuthState> get authStateChanges => changes.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('Falha no login não impede um login seguinte', () async {
    final repository = _FakeAuthRepository();
    final controller = AuthController(repository);

    repository.changes.addError(AuthRetryableFetchException());
    await pumpEventQueue();
    expect(controller.isAuthenticated, false);

    const user = User(
      id: 'usuario',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
    );
    repository.changes.add(
      AuthState(
        AuthChangeEvent.signedIn,
        Session(accessToken: 'teste', tokenType: 'bearer', user: user),
      ),
    );
    await pumpEventQueue();
    expect(controller.isAuthenticated, true);
  });
}
