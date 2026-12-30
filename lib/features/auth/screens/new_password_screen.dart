import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shopping_list/screens/main_screen.dart';
import '../state/auth_controller.dart';
import '../utils/auth_messages.dart';
import '../widgets/auth_error_text.dart';

/// Aberta pelo link de recuperação, que já conecta o usuário à conta.
class NewPasswordScreen extends StatefulWidget {
  const NewPasswordScreen({super.key});

  @override
  State<NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends State<NewPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _isObscured = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _error = null);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<AuthController>().updateProfile(
        password: _password.text.trim(),
      );
      if (!mounted) return;
      _openApp();
      messenger.showSnackBar(
        const SnackBar(content: Text('Senha alterada com sucesso!')),
      );
    } catch (e) {
      if (mounted) setState(() => _error = describeAuthError(e));
    }
  }

  void _openApp() => Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const MainScreen()),
    (_) => false,
  );

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nova senha'),
        automaticallyImplyLeading: false,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('Crie uma nova senha para ${auth.userEmail ?? 'sua conta'}.'),
            if (auth.usesGoogle) ...[
              const SizedBox(height: 12),
              const Text(
                'Você também entra com o Google, então criar uma senha é '
                'opcional. Ela vale só para este app e não muda a senha da sua '
                'conta do Google.',
              ),
            ],
            const SizedBox(height: 24),
            TextFormField(
              controller: _password,
              obscureText: _isObscured,
              autofillHints: const [AutofillHints.newPassword],
              validator: validateNewPassword,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Nova senha',
                helperText: 'Pelo menos 6 caracteres e uma letra maiúscula',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _isObscured ? 'Mostrar senha' : 'Ocultar senha',
                  icon: Icon(
                    _isObscured
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(() => _isObscured = !_isObscured),
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _confirmation,
              obscureText: _isObscured,
              validator: (value) => value?.trim() == _password.text.trim()
                  ? null
                  : 'As senhas não são iguais',
              onFieldSubmitted: (_) => _save(),
              decoration: const InputDecoration(
                labelText: 'Repita a nova senha',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),
            AuthErrorText(_error),
            FilledButton(
              onPressed: auth.isLoading ? null : _save,
              child: Text(auth.isLoading ? 'Salvando...' : 'Salvar senha'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: auth.isLoading ? null : _openApp,
              child: const Text('Continuar sem trocar'),
            ),
          ],
        ),
      ),
    );
  }
}
