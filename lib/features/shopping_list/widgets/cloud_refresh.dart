import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/shopping_list_controller.dart';

/// Permite puxar o conteúdo para buscar as listas da nuvem.
///
/// [child] precisa ser rolável mesmo quando o conteúdo cabe na tela.
class CloudRefresh extends StatelessWidget {
  final Widget child;

  const CloudRefresh({super.key, required this.child});

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async {
      final messenger = ScaffoldMessenger.of(context);
      final result = await context
          .read<ShoppingListController>()
          .refreshFromCloud();
      final message = switch (result) {
        CloudRefreshResult.updated => null,
        CloudRefreshResult.signedOut =>
          'Entre na sua conta para ver suas listas em outros aparelhos.',
        CloudRefreshResult.offline =>
          'Sem conexão. Tente novamente mais tarde.',
        CloudRefreshResult.pending =>
          'Há alterações sendo enviadas. Atualize novamente em instantes.',
        CloudRefreshResult.failed => 'Não foi possível atualizar as listas.',
      };
      if (message != null) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    },
    child: child,
  );
}
