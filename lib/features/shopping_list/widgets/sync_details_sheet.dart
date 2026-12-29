import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/services/sync_service.dart';
import '../models/category.dart';
import '../models/pending_operation.dart';
import '../models/shopping_item.dart';
import '../services/sync_messages.dart';
import '../state/shopping_list_controller.dart';
import 'sync_status_indicator.dart';

/// Abre os detalhes da sincronização: o que falta enviar e o que falhou.
Future<void> showSyncDetails(BuildContext context) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => const _SyncDetailsSheet(),
);

class _Details {
  final List<PendingOperation> failed;

  /// Quantas alterações faltam enviar em cada lista, pelo nome.
  final Map<String, int> pending;
  final Map<String, String> names;

  const _Details(this.failed, this.pending, this.names);

  static String? listIdOf(PendingOperation op) =>
      op.payload['listId'] as String? ??
      (op.type == PendingOperationType.createList ? op.targetId : null);

  String listName(PendingOperation op) =>
      names[listIdOf(op)] ??
      (op.type == PendingOperationType.deleteList
          ? 'Listas excluídas'
          : 'Outras alterações');

  static Future<_Details> load(
    SyncService sync,
    ShoppingListController controller,
  ) async {
    final operations = await sync.unsentOperations();
    final names = {
      for (final list in controller.shoppingLists) list.id: list.name,
    };
    final failed = operations.where((op) => op.hasFailed).toList();
    for (final id in {for (final op in failed) listIdOf(op)}) {
      if (id == null) continue;
      final data = await controller.getHistoryListData(id);
      for (final c in data['categories'] as List<Category>) {
        names[c.id] = c.name;
      }
      for (final i in data['items'] as List<ShoppingItem>) {
        names[i.id] = i.name;
      }
    }
    final details = _Details(failed, {}, names);
    for (final op in operations.where((op) => !op.hasFailed)) {
      details.pending.update(
        details.listName(op),
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    return details;
  }
}

class _SyncDetailsSheet extends StatefulWidget {
  const _SyncDetailsSheet();

  @override
  State<_SyncDetailsSheet> createState() => _SyncDetailsSheetState();
}

class _SyncDetailsSheetState extends State<_SyncDetailsSheet> {
  bool _isWorking = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _isWorking = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  Future<void> _retry() => _run(() async {
    final sync = context.read<SyncService>();
    final controller = context.read<ShoppingListController>();
    await sync.retryFailed();
    // Também resolve o que mudou em outro aparelho
    await controller.refreshFromCloud();
  });

  Future<void> _discard(PendingOperation op, String description) async {
    final sync = context.read<SyncService>();
    final controller = context.read<ShoppingListController>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Descartar alteração?'),
        content: Text(
          '$description\n\nEla será desfeita neste aparelho, que ficará igual '
          'à nuvem. Isso não pode ser desfeito.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            child: const Text('Descartar'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    await _run(() async {
      await sync.discardFailed(op.id);
      await controller.refreshFromCloud();
    });
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final sync = context.watch<SyncService>();
    final controller = context.watch<ShoppingListController>();
    final status = sync.status;
    final (icon, label) = syncStatusLabel(sync);
    // Descartar sem conexão deixaria na tela algo que não existe na nuvem
    final canAct = !_isWorking && status != SyncStatusState.offline;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: FutureBuilder(
          future: _Details.load(sync, controller),
          builder: (context, snapshot) {
            final details = snapshot.data ?? const _Details([], {}, {});
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              children: [
                Row(
                  children: [
                    Icon(icon),
                    const SizedBox(width: 12),
                    Expanded(child: Text(label, style: textTheme.titleMedium)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(switch (status) {
                  SyncStatusState.idle =>
                    'Todas as suas alterações estão na nuvem.',
                  SyncStatusState.syncing =>
                    'Suas alterações estão sendo enviadas.',
                  SyncStatusState.waiting =>
                    'O servidor não respondeu. O app tenta de novo sozinho.',
                  SyncStatusState.offline =>
                    'Suas alterações estão salvas neste aparelho e serão '
                        'enviadas quando a conexão voltar.',
                  SyncStatusState.error =>
                    'A nuvem não aceitou parte das alterações. Elas continuam '
                        'salvas neste aparelho.',
                }),
                if (details.failed.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Com falha', style: textTheme.titleSmall),
                  for (final op in details.failed)
                    _FailureTile(
                      title: describeOperation(op, (id) => details.names[id]),
                      listName: details.listName(op),
                      reason: describeError(op),
                      onDiscard: canAct
                          ? () => _discard(
                              op,
                              describeOperation(op, (id) => details.names[id]),
                            )
                          : null,
                    ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: canAct ? _retry : null,
                    child: Text(
                      _isWorking ? 'Tentando...' : 'Tentar novamente',
                    ),
                  ),
                ],
                if (details.pending.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Falta enviar', style: textTheme.titleSmall),
                  const SizedBox(height: 4),
                  for (final MapEntry(key: name, value: count)
                      in details.pending.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        count == 1
                            ? '$name: 1 alteração'
                            : '$name: $count alterações',
                      ),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FailureTile extends StatelessWidget {
  final String title;
  final String listName;
  final String reason;
  final VoidCallback? onDiscard;

  const _FailureTile({
    required this.title,
    required this.listName,
    required this.reason,
    required this.onDiscard,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text('$listName\n$reason'),
    isThreeLine: true,
    trailing: TextButton(onPressed: onDiscard, child: const Text('Descartar')),
  );
}
