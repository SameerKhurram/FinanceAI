import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/budget_validator.dart';

class CategoryBudget {
  const CategoryBudget({
    required this.id,
    required this.category,
    required this.limit,
    required this.month,
    required this.year,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String category;
  final double limit;
  final int month;
  final int year;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  // URI encoding preserves distinct category values and escapes path separators.
  static String documentId({
    required String category,
    required int month,
    required int year,
  }) =>
      '${year}_${month.toString().padLeft(2, '0')}_${Uri.encodeComponent(category)}';

  String get deterministicId =>
      documentId(category: category, month: month, year: year);

  CategoryBudget copyWith({double? limit}) => CategoryBudget(
    id: id,
    category: category,
    limit: limit ?? this.limit,
    month: month,
    year: year,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  factory CategoryBudget.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) => CategoryBudget.fromMap(snapshot.id, snapshot.data() ?? {});

  factory CategoryBudget.fromMap(String id, Map<String, dynamic> data) {
    final category = data['category'] as String?;
    final limit = (data['limit'] as num?)?.toDouble() ?? 0;
    final month = data['month'] is int ? data['month'] as int : 0;
    final year = data['year'] is int ? data['year'] as int : 0;
    final error = BudgetValidator.validate(
      category: category,
      limit: limit,
      month: month,
      year: year,
      allowLegacy: true,
    );
    if (error != null) throw FormatException('Invalid budget: $error');
    return CategoryBudget(
      id: id,
      category: category!,
      limit: limit,
      month: month,
      year: year,
      createdAt: _parseDate(data['createdAt']),
      updatedAt: _parseDate(data['updatedAt']),
    );
  }

  Map<String, dynamic> toCreateMap() => {
    'category': category,
    'limit': limit,
    'month': month,
    'year': year,
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  Map<String, dynamic> toUpdateMap() => {
    'limit': limit,
    'updatedAt': FieldValue.serverTimestamp(),
  };

  static DateTime? _parseDate(Object? value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }
}
