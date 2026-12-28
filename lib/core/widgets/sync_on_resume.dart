import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../services/sync_service.dart';

/// Envia as alterações pendentes quando o app volta ao primeiro plano.
class SyncOnResume extends StatefulWidget {
  final Widget child;

  const SyncOnResume({super.key, required this.child});

  @override
  State<SyncOnResume> createState() => _SyncOnResumeState();
}

class _SyncOnResumeState extends State<SyncOnResume> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(
      onResume: () => context.read<SyncService>().processQueue(),
    );
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
