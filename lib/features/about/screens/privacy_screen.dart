import 'package:flutter/material.dart';

/// Explica quais dados o app guarda, onde e quem tem acesso.
///
/// O texto descreve o comportamento atual: revise-o ao mudar o que é guardado
/// ou enviado, e acrescente um contato antes de publicar o app.
class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  static const _sections = [
    (
      'Sem conta',
      'Suas listas e compras ficam só neste aparelho. Nada é enviado para a '
          'nuvem do app.',
    ),
    (
      'Com conta',
      'Guardamos na nuvem seu nome, seu e-mail e o que você registra no app: '
          'listas, categorias, itens, preços e o histórico de compras, com '
          'local, data e valor. Se você entrar com o Google, também guardamos '
          'o endereço da sua foto de perfil.\n\n'
          'Usamos esses dados para identificar sua conta e mostrar suas listas '
          'nos seus aparelhos.',
    ),
    (
      'Idade e localização',
      'Se você preencher esses campos no perfil, eles ficam só neste aparelho. '
          'O app não acessa o GPS.',
    ),
    (
      'Onde ficam e quem acessa',
      'Os dados da conta ficam no Supabase, o serviço de nuvem usado pelo app. '
          'Outros usuários não têm acesso a eles. Quem administra o app pode '
          'acessá-los para manter o serviço funcionando.\n\n'
          'O login com o Google é feito na página do próprio Google, e o app '
          'não recebe sua senha.',
    ),
    (
      'O que não fazemos',
      'O app não mostra anúncios nem usa ferramentas de rastreamento. O PDF de '
          'uma compra só sai do aparelho se você o compartilhar.',
    ),
    (
      'Backup do aparelho',
      'Se o backup do Android estiver ativado, ele pode incluir os dados que o '
          'app guarda no aparelho. Isso é controlado nas configurações do '
          'sistema.',
    ),
    (
      'Exclusão',
      'Ao sair da conta ou desinstalar o app, os dados da nuvem continuam '
          'guardados. Itens excluídos de uma lista deixam de aparecer, mas o '
          'registro deles permanece na nuvem enquanto a lista existir. Ainda '
          'não é possível excluir a conta pelo app.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Privacidade')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        children: [
          for (final (title, text) in _sections) ...[
            const SizedBox(height: 16),
            Text(title, style: textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(text, style: textTheme.bodyMedium),
          ],
        ],
      ),
    );
  }
}
