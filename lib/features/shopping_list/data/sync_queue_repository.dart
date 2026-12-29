import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/discarded_changes.dart';
import '../models/pending_operation.dart';

/// Repository for persisting and loading pending sync operations.
///
/// Uses SharedPreferences to store the queue so operations survive app restarts.
class SyncQueueRepository {
  static const String _queueKey = 'pending_sync_queue';
  static const String _discardedKey = 'discarded_changes';

  final SharedPreferences _prefs;

  SyncQueueRepository(this._prefs);

  /// Factory to create an instance asynchronously.
  static Future<SyncQueueRepository> create() async {
    final prefs = await SharedPreferences.getInstance();
    return SyncQueueRepository(prefs);
  }

  /// Loads all pending operations from storage.
  Future<List<PendingOperation>> loadQueue() async => _readQueue();

  /// Leitura síncrona. Quem altera a fila deve ler e gravar sem `await` entre
  /// os dois, para não sobrescrever uma alteração simultânea.
  List<PendingOperation> _readQueue() {
    final jsonString = _prefs.getString(_queueKey);
    if (jsonString == null || jsonString.isEmpty) {
      return [];
    }

    try {
      final List<dynamic> jsonList = jsonDecode(jsonString);
      return jsonList
          .map(
            (json) => PendingOperation.fromJson(json as Map<String, dynamic>),
          )
          .toList();
    } catch (e) {
      return [];
    }
  }

  /// Saves the entire queue to storage.
  Future<void> saveQueue(List<PendingOperation> operations) async {
    final jsonList = operations.map((op) => op.toJson()).toList();
    final jsonString = jsonEncode(jsonList);
    await _prefs.setString(_queueKey, jsonString);
  }

  /// Enqueues a new operation at the end of the queue.
  Future<void> enqueue(PendingOperation operation) => enqueueAll([operation]);

  /// Enqueues several operations, preserving their order.
  Future<void> enqueueAll(List<PendingOperation> operations) async {
    await saveQueue([..._readQueue(), ...operations]);
  }

  /// Removes an operation from the queue by its ID.
  Future<void> remove(String operationId) =>
      transform((queue) => queue.where((op) => op.id != operationId).toList());

  /// Replaces an operation, if it is still in the queue.
  Future<void> replace(PendingOperation operation) => transform(
    (queue) => [for (final op in queue) op.id == operation.id ? operation : op],
  );

  /// Changes the queue atomically.
  Future<void> transform(
    List<PendingOperation> Function(List<PendingOperation> queue) change,
  ) => saveQueue(change(_readQueue()));

  /// Avisos de alterações descartadas que o usuário ainda não viu.
  List<DiscardedChanges> loadDiscarded() {
    final json = _prefs.getString(_discardedKey);
    if (json == null) return [];
    try {
      return [
        for (final entry in jsonDecode(json) as List)
          DiscardedChanges.fromJson(entry as Map<String, dynamic>),
      ];
    } catch (e) {
      return [];
    }
  }

  Future<void> saveDiscarded(List<DiscardedChanges> changes) =>
      _prefs.setString(
        _discardedKey,
        jsonEncode([for (final c in changes) c.toJson()]),
      );

  /// Clears all pending operations (useful for testing or reset).
  Future<void> clear() async {
    await _prefs.remove(_queueKey);
  }
}
