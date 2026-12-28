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

  /// Motivo da recusa definitiva pelo banco. Nulo enquanto puder ser enviada.
  final String? error;

  const PendingOperation({
    required this.id,
    required this.type,
    required this.payload,
    required this.timestamp,
    this.retryCount = 0,
    this.ownerId,
    this.error,
  });

  bool get hasFailed => error != null;

  bool get isCreate =>
      type == PendingOperationType.createList ||
      type == PendingOperationType.createCategory ||
      type == PendingOperationType.createItem;

  bool get isDelete =>
      type == PendingOperationType.deleteList ||
      type == PendingOperationType.deleteCategory ||
      type == PendingOperationType.deleteItem;

  /// ID do registro criado, alterado ou excluído.
  String? get targetId => switch (type) {
    // Versões anteriores gravavam o ID da criação como `tempId`
    PendingOperationType.createList ||
    PendingOperationType.createCategory ||
    PendingOperationType.createItem =>
      (payload['id'] ?? payload['tempId']) as String?,
    PendingOperationType.renameList ||
    PendingOperationType.updateList ||
    PendingOperationType.finalizeList ||
    PendingOperationType.deleteList => payload['listId'] as String?,
    PendingOperationType.updateCategory ||
    PendingOperationType.deleteCategory => payload['categoryId'] as String?,
    PendingOperationType.updateItem ||
    PendingOperationType.deleteItem => payload['itemId'] as String?,
  };

  /// IDs de outros registros que precisam existir no banco antes desta operação.
  List<String> get requiredIds => switch (type) {
    PendingOperationType.createCategory => [?payload['listId'] as String?],
    PendingOperationType.createItem => [
      ?payload['listId'] as String?,
      ?payload['categoryId'] as String?,
    ],
    PendingOperationType.updateItem => [?payload['categoryId'] as String?],
    _ => const [],
  };

  PendingOperation copyWith({
    String? id,
    PendingOperationType? type,
    Map<String, dynamic>? payload,
    DateTime? timestamp,
    int? retryCount,
    String? ownerId,
    String? error,
  }) {
    return PendingOperation(
      id: id ?? this.id,
      type: type ?? this.type,
      payload: payload ?? this.payload,
      timestamp: timestamp ?? this.timestamp,
      retryCount: retryCount ?? this.retryCount,
      ownerId: ownerId ?? this.ownerId,
      error: error ?? this.error,
    );
  }

  /// Volta a operação recusada para a fila de envio.
  PendingOperation cleared() => PendingOperation(
    id: id,
    type: type,
    payload: payload,
    timestamp: timestamp,
    ownerId: ownerId,
  );

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type.name,
      'payload': payload,
      'timestamp': timestamp.toIso8601String(),
      'retryCount': retryCount,
      'ownerId': ownerId,
      'error': error,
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
      error: json['error'] as String?,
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
  updateList,
  finalizeList,
  deleteList,
  createCategory,
  updateCategory,
  deleteCategory,
  createItem,
  updateItem,
  deleteItem,
}
