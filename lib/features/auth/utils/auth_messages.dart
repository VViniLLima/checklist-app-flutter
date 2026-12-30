import 'package:supabase_flutter/supabase_flutter.dart';

const _expiredLink =
    'O link expirou ou já foi usado. Peça um novo e tente outra vez.';

const _messages = {
  'invalid_credentials': 'E-mail ou senha incorretos.',
  'email_not_confirmed':
      'Confirme seu e-mail antes de entrar. Procure a mensagem também no spam.',
  'user_already_exists': 'Este e-mail já tem uma conta.',
  'email_exists': 'Este e-mail já está em uso.',
  'email_address_invalid': 'Informe um e-mail válido.',
  'email_address_not_authorized':
      'Ainda não é possível enviar mensagens para este e-mail.',
  'weak_password': 'Escolha uma senha mais forte.',
  'same_password': 'A nova senha precisa ser diferente da atual.',
  'reauthentication_needed':
      'Por segurança, saia da conta e entre de novo antes de trocar a senha.',
  'signup_disabled': 'A criação de contas está desativada no momento.',
  'user_banned': 'Esta conta está bloqueada.',
  'over_email_send_rate_limit':
      'Muitos e-mails pedidos em pouco tempo. Aguarde e tente de novo.',
  'over_request_rate_limit': 'Muitas tentativas. Aguarde e tente de novo.',
  'session_not_found': 'Sua sessão expirou. Entre novamente.',
  'refresh_token_not_found': 'Sua sessão expirou. Entre novamente.',
  'refresh_token_already_used': 'Sua sessão expirou. Entre novamente.',
  'otp_expired': _expiredLink,
  'flow_state_expired': _expiredLink,
  'flow_state_not_found': _expiredLink,
};

const _linkCodes = {
  'otp_expired',
  'flow_state_expired',
  'flow_state_not_found',
  'bad_code_verifier',
  'access_denied',
};

/// Se o erro veio de um link aberto (e-mail ou retorno do Google), e não de
/// uma renovação da sessão em segundo plano.
bool isAuthLinkError(Object error) =>
    error is AuthPKCEGrantCodeExchangeError ||
    error is AuthException &&
        (_linkCodes.contains(error.code) ||
            _linkCodes.contains(error.statusCode) ||
            _isMissingVerifier(error));

/// O link só funciona no aparelho que o pediu, onde está a chave dele.
bool _isMissingVerifier(AuthException error) =>
    error.code == 'bad_code_verifier' ||
    error.message.contains('Code verifier');

/// Explica um erro de login, cadastro ou senha em linguagem simples.
String describeAuthError(Object error) {
  if (error is AuthRetryableFetchException) {
    // Com código, o servidor respondeu; sem código, não houve conexão
    return error.statusCode == null
        ? 'Sem conexão com o servidor. Verifique a internet e tente de novo.'
        : 'O servidor não respondeu. Tente de novo em instantes.';
  }
  if (error is AuthException) {
    if (_isMissingVerifier(error)) {
      return 'Não foi possível entrar por este link. Abra-o no mesmo aparelho '
          'em que o pediu, ou entre com e-mail e senha.';
    }
    // Nos erros de link, o código específico vem em `statusCode`
    final message = _messages[error.statusCode] ?? _messages[error.code];
    if (message != null) return message;
  }
  return 'Algo deu errado. Tente de novo.';
}

String? validateEmail(String? value) {
  final email = value?.trim() ?? '';
  if (email.isEmpty) return 'Informe seu e-mail';
  return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)
      ? null
      : 'E-mail inválido';
}

/// Regras para criar ou trocar a senha.
String? validateNewPassword(String? value) {
  final password = value?.trim() ?? '';
  if (password.isEmpty) return 'Informe a senha';
  if (password.length < 6) return 'A senha deve ter pelo menos 6 caracteres';
  if (!password.contains(RegExp(r'[A-Z]'))) {
    return 'A senha deve conter pelo menos uma letra maiúscula';
  }
  return null;
}
