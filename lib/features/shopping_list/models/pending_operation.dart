/// Represents a pending sync operation that needs to be replayed
/// when the device comes back online.
class PendingOperation {
  final String id;
  final PendingOperationType type;
  final Map<String, dynamic> payload;
  final DateTime timestamp;
  final int retryCount;

  /// Conta que fez a alteração. A operação só pode ser enviada por ela.
  /// Nulo quando não foi possível identificar (versões anteriores).
  final String? ownerId;

  const PendingOperation({
    required this.id,
    required this.type,
    required this.payload,
    required this.timestamp,
    this.retryCount = 0,
    this.ownerId,
  });

  PendingOperation copyWith({
    String? id,
    PendingOperationType? type,
    Map<String, dynamic>? payload,
    DateTime? timestamp,
    int? retryCount,
    String? ownerId,
  }) {
    return PendingOperation(
      id: id ?? this.id,
      type: type ?? this.type,
      payload: payload ?? this.payload,
      timestamp: timestamp ?? this.timestamp,
      retryCount: retryCount ?? this.retryCount,
      ownerId: ownerId ?? this.ownerId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type.name,
      'payload': payload,
      'timestamp': timestamp.toIso8601String(),
      'retryCount': retryCount,
      'ownerId': ownerId,
    };
  }

  factory PendingOperation.fromJson(Map<String, dynamic> json) {
    return PendingOperation(
      id: json['id'] as String,
      type: PendingOperationType.values.firstWhere(
        (e) => e.name == json['type'] as String,
      ),
      payload: json['payload'] as Map<String, dynamic>,
      timestamp: DateTime.parse(json['timestamp'] as String),
      retryCount: json['retryCount'] as int? ?? 0,
      ownerId: json['ownerId'] as String?,
    );
  }

  @override
  String toString() {
    return 'PendingOperation(id: $id, type: $type, retryCount: $retryCount)';
  }
}

enum PendingOperationType {
  createList,
  renameList,
  deleteList,
  createCategory,
  updateCategory,
  deleteCategory,
  createItem,
  updateItem,
  deleteItem,
}
