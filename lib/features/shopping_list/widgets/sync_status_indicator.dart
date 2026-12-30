import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/services/sync_service.dart';
import '../../auth/state/auth_controller.dart';
import 'sync_details_sheet.dart';

/// Mostra se os dados da conta já estão na nuvem. Tocar abre os detalhes.
///
/// Não aparece para visitantes, que não usam a nuvem.
class SyncStatusIndicator extends StatelessWidget {
  final Color color;

  /// Texto acima do status. Faz parte da área de toque, que assim fica grande o
  /// bastante.
  final Widget title;

  const SyncStatusIndicator({
    super.key,
    required this.color,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    if (!context.watch<AuthController>().isAuthenticated) {
      return title;
    }
    final sync = context.watch<SyncService>();
    final (icon, label) = syncStatusLabel(sync);

    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => showSyncDetails(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              title,
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 14, color: color),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: color),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ícone e texto curto para o status atual.
(IconData, String) syncStatusLabel(SyncService sync) {
  final pending = sync.pendingCount;
  final pendingText = pending == 1 ? '1 pendente' : '$pending pendentes';
  return switch (sync.status) {
    SyncStatusState.idle => (Icons.cloud_done_outlined, 'Sincronizado'),
    SyncStatusState.syncing => (Icons.cloud_upload_outlined, 'Enviando...'),
    SyncStatusState.waiting => (
      Icons.cloud_queue,
      'Aguardando envio, $pendingText',
    ),
    SyncStatusState.offline => (
      Icons.cloud_off_outlined,
      pending == 0 ? 'Offline' : 'Offline, $pendingText',
    ),
    SyncStatusState.error => (
      Icons.error_outline,
      sync.failedCount == 1
          ? 'Falha em 1 alteração'
          : 'Falha em ${sync.failedCount} alterações',
    ),
  };
}
