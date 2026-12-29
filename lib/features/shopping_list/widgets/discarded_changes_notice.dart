import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/services/sync_service.dart';
import '../models/discarded_changes.dart';

/// Avisa quando alterações feitas aqui se perderam porque a lista foi excluída
/// ou finalizada em outro aparelho.
class DiscardedChangesNotice extends StatefulWidget {
  final Widget child;

  const DiscardedChangesNotice({super.key, required this.child});

  @override
  State<DiscardedChangesNotice> createState() => _DiscardedChangesNoticeState();
}

class _DiscardedChangesNoticeState extends State<DiscardedChangesNotice> {
  bool _isShowing = false;

  Future<void> _show() async {
    if (!mounted || _isShowing) return;
    final sync = context.read<SyncService>();
    final changes = sync.discardedChanges;
    if (changes.isEmpty || ModalRoute.of(context)?.isCurrent != true) return;

    _isShowing = true;
    final seen = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Alterações não aplicadas'),
        content: SingleChildScrollView(
          child: Text(changes.map(_describe).join('\n\n')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Entendi'),
          ),
        ],
      ),
    );
    if (seen == true) await sync.clearDiscardedChanges();
    _isShowing = false;
  }

  static String _describe(DiscardedChanges change) {
    final event = change.wasFinalized ? 'finalizada' : 'excluída';
    final lost = change.count == 1
        ? '1 alteração feita aqui não foi aplicada.'
        : '${change.count} alterações feitas aqui não foram aplicadas.';
    return 'A lista "${change.listName}" foi $event em outro aparelho. $lost';
  }

  @override
  Widget build(BuildContext context) {
    final hasChanges = context.select<SyncService, bool>(
      (sync) => sync.discardedChanges.isNotEmpty,
    );
    // Também refaz a tela quando ela volta a ser a visível
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    if (hasChanges && isCurrent && !_isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _show());
    }
    return widget.child;
  }
}
