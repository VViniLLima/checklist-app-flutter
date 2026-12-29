import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/shopping_list_controller.dart';

/// Pergunta, ao entrar na conta, se o usuário quer levar as listas que criou
/// sem conta.
class GuestListsPrompt extends StatefulWidget {
  final Widget child;

  const GuestListsPrompt({super.key, required this.child});

  @override
  State<GuestListsPrompt> createState() => _GuestListsPromptState();
}

class _GuestListsPromptState extends State<GuestListsPrompt> {
  bool _isAsking = false;

  Future<void> _ask() async {
    if (!mounted || _isAsking) return;
    final controller = context.read<ShoppingListController>();
    if (!controller.shouldAskAboutGuestLists) return;
    // O login pode abrir a tela inicial duas vezes: só a visível pergunta
    if (ModalRoute.of(context)?.isCurrent != true) return;

    _isAsking = true;
    await askAboutGuestLists(context);
    _isAsking = false;
  }

  @override
  Widget build(BuildContext context) {
    final shouldAsk = context.select<ShoppingListController, bool>(
      (controller) => controller.shouldAskAboutGuestLists,
    );
    // Também refaz a tela quando ela volta a ser a visível
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    if (shouldAsk && isCurrent && !_isAsking) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
    }
    return widget.child;
  }
}

/// Mostra a pergunta e executa a escolha.
Future<void> askAboutGuestLists(BuildContext context) async {
  final controller = context.read<ShoppingListController>();
  final messenger = ScaffoldMessenger.of(context);
  final count = controller.guestLists.length;

  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Levar suas listas para a conta?'),
      content: Text(
        count == 1
            ? 'Há 1 lista criada sem conta neste aparelho. Na sua conta, ela '
                  'fica salva na nuvem e aparece nos seus outros aparelhos.'
            : 'Há $count listas criadas sem conta neste aparelho. Na sua '
                  'conta, elas ficam salvas na nuvem e aparecem nos seus '
                  'outros aparelhos.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Agora não'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(count == 1 ? 'Levar lista' : 'Levar listas'),
        ),
      ],
    ),
  );
  // Fechada sem escolher: pergunta de novo na próxima vez
  if (accepted == null) return;

  final String message;
  if (accepted) {
    message = switch (await controller.importGuestLists()) {
      null => 'Não foi possível levar as listas. Tente de novo no menu.',
      1 => '1 lista agora está na sua conta.',
      final moved => '$moved listas agora estão na sua conta.',
    };
  } else {
    await controller.declineGuestLists();
    message = 'Você pode levar as listas depois, em Configurações.';
  }
  messenger.showSnackBar(SnackBar(content: Text(message)));
}
