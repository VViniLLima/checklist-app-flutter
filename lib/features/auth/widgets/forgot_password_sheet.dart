import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/auth_controller.dart';
import '../utils/auth_messages.dart';
import 'auth_error_text.dart';

/// Pede o e-mail e envia o link para criar uma nova senha.
Future<void> showForgotPasswordSheet(
  BuildContext context, {
  String email = '',
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => ForgotPasswordSheet(initialEmail: email),
);

class ForgotPasswordSheet extends StatefulWidget {
  final String initialEmail;

  const ForgotPasswordSheet({super.key, this.initialEmail = ''});

  @override
  State<ForgotPasswordSheet> createState() => _ForgotPasswordSheetState();
}

class _ForgotPasswordSheetState extends State<ForgotPasswordSheet> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);
  String? _error;
  String? _sentTo;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_formKey.currentState!.validate()) return;
    final email = _email.text.trim();
    setState(() => _error = null);
    try {
      await context.read<AuthController>().requestPasswordReset(email);
      if (mounted) setState(() => _sentTo = email);
    } catch (e) {
      if (mounted) setState(() => _error = describeAuthError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final isLoading = context.watch<AuthController>().isLoading;
    final sentTo = _sentTo;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          0,
          24,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: sentTo != null
                ? [
                    Text('Confira seu e-mail', style: textTheme.titleLarge),
                    const SizedBox(height: 12),
                    // Não confirma se a conta existe, por segurança
                    Text(
                      'Se houver uma conta com $sentTo, você vai receber um '
                      'link para criar uma nova senha.\n\n'
                      'Abra o link neste mesmo aparelho. Se a mensagem não '
                      'chegar em alguns minutos, procure no spam.',
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Entendi'),
                    ),
                  ]
                : [
                    Text('Recuperar a senha', style: textTheme.titleLarge),
                    const SizedBox(height: 12),
                    const Text(
                      'Informe o e-mail da sua conta para receber um link e '
                      'criar uma nova senha.',
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      validator: validateEmail,
                      onFieldSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        labelText: 'E-mail',
                        prefixIcon: Icon(Icons.email_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    AuthErrorText(_error),
                    FilledButton(
                      onPressed: isLoading ? null : _send,
                      child: Text(isLoading ? 'Enviando...' : 'Enviar link'),
                    ),
                  ],
          ),
        ),
      ),
    );
  }
}
