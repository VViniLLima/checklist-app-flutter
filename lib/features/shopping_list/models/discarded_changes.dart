/// Alterações deste aparelho que não puderam ser aplicadas, porque a lista foi
/// excluída ou finalizada em outro. Guardadas até o usuário ver o aviso.
class DiscardedChanges {
  final String ownerId;
  final String listId;
  final String listName;

  /// Se a lista foi finalizada. Caso contrário, foi excluída.
  final bool wasFinalized;
  final int count;

  const DiscardedChanges({
    required this.ownerId,
    required this.listId,
    required this.listName,
    required this.wasFinalized,
    required this.count,
  });

  Map<String, dynamic> toJson() => {
    'ownerId': ownerId,
    'listId': listId,
    'listName': listName,
    'wasFinalized': wasFinalized,
    'count': count,
  };

  factory DiscardedChanges.fromJson(Map<String, dynamic> json) =>
      DiscardedChanges(
        ownerId: json['ownerId'] as String,
        listId: json['listId'] as String,
        listName: json['listName'] as String,
        wasFinalized: json['wasFinalized'] as bool,
        count: json['count'] as int,
      );
}
