import 'package:flutter/foundation.dart';

import 'item_sort.dart';

/// Representa uma lista de compras completa
///
/// Cada lista contém um nome e um ID único
@immutable
class ShoppingList {
  final String id;
  final String name;
  final String ownerId;
  final DateTime createdAt;
  final DateTime lastModifiedAt;
  final bool isCompleted;
  final bool isFavorite;
  final ItemSort itemSort;
  final String? purchaseLocation;
  final DateTime? purchaseDate;
  final double? totalSpent;

  const ShoppingList({
    required this.id,
    required this.name,
    required this.ownerId,
    required this.createdAt,
    required this.lastModifiedAt,
    this.isCompleted = false,
    this.isFavorite = false,
    this.itemSort = ItemSort.oldest,
    this.purchaseLocation,
    this.purchaseDate,
    this.totalSpent,
  });

  ShoppingList copyWith({
    String? id,
    String? name,
    String? ownerId,
    DateTime? createdAt,
    DateTime? lastModifiedAt,
    bool? isCompleted,
    bool? isFavorite,
    ItemSort? itemSort,
    String? purchaseLocation,
    DateTime? purchaseDate,
    double? totalSpent,
  }) {
    return ShoppingList(
      id: id ?? this.id,
      name: name ?? this.name,
      ownerId: ownerId ?? this.ownerId,
      createdAt: createdAt ?? this.createdAt,
      lastModifiedAt: lastModifiedAt ?? this.lastModifiedAt,
      isCompleted: isCompleted ?? this.isCompleted,
      isFavorite: isFavorite ?? this.isFavorite,
      itemSort: itemSort ?? this.itemSort,
      purchaseLocation: purchaseLocation ?? this.purchaseLocation,
      purchaseDate: purchaseDate ?? this.purchaseDate,
      totalSpent: totalSpent ?? this.totalSpent,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'ownerId': ownerId,
      'createdAt': createdAt.toIso8601String(),
      'lastModifiedAt': lastModifiedAt.toIso8601String(),
      'isCompleted': isCompleted,
      'isFavorite': isFavorite,
      'itemSort': itemSort.code,
      'purchaseLocation': purchaseLocation,
      'purchaseDate': purchaseDate?.toIso8601String(),
      'totalSpent': totalSpent,
    };
  }

  factory ShoppingList.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.parse(json['createdAt'] as String);
    return ShoppingList(
      id: json['id'] as String,
      name: json['name'] as String,
      ownerId: json['ownerId'] as String? ?? '',
      createdAt: createdAt,
      lastModifiedAt: json['lastModifiedAt'] != null
          ? DateTime.parse(json['lastModifiedAt'] as String)
          : (json['updatedAt'] != null
                ? DateTime.parse(json['updatedAt'] as String)
                : createdAt),
      isCompleted: json['isCompleted'] as bool? ?? false,
      isFavorite: json['isFavorite'] as bool? ?? false,
      itemSort: ItemSort.fromCode(json['itemSort']),
      purchaseLocation: json['purchaseLocation'] as String?,
      purchaseDate: json['purchaseDate'] != null
          ? DateTime.parse(json['purchaseDate'] as String)
          : null,
      totalSpent: (json['totalSpent'] as num?)?.toDouble(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ShoppingList &&
        other.id == id &&
        other.name == name &&
        other.ownerId == ownerId &&
        other.createdAt == createdAt &&
        other.lastModifiedAt == lastModifiedAt &&
        other.isCompleted == isCompleted &&
        other.isFavorite == isFavorite &&
        other.itemSort == itemSort &&
        other.purchaseLocation == purchaseLocation &&
        other.purchaseDate == purchaseDate &&
        other.totalSpent == totalSpent;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    ownerId,
    createdAt,
    lastModifiedAt,
    isCompleted,
    isFavorite,
    itemSort,
    purchaseLocation,
    purchaseDate,
    totalSpent,
  );

  @override
  String toString() {
    return 'ShoppingList(id: $id, name: $name, ownerId: $ownerId, isCompleted: $isCompleted, totalSpent: $totalSpent, lastModifiedAt: $lastModifiedAt)';
  }
}
