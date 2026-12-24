import 'package:cloud_firestore/cloud_firestore.dart';

enum GoalStatus { active, completed, overdue }

class FinancialGoal {
  const FinancialGoal({
    required this.id,
    required this.name,
    this.category,
    required this.targetAmount,
    required this.initialSavedAmount,
    required this.targetDate,
    this.createdAt,
    this.updatedAt,
    this.contributionTotal = 0,
  });

  static const categories = [
    'Emergency Fund',
    'Education',
    'Travel',
    'Vehicle',
    'Home',
    'Technology',
    'Other',
  ];

  final String id;
  final String name;
  final String? category;
  final double targetAmount;
  final double initialSavedAmount;
  final DateTime targetDate;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Transient sum supplied by the contribution stream; never serialized.
  final double contributionTotal;

  FinancialGoal withContributionTotal(double total) => FinancialGoal(
    id: id,
    name: name,
    category: category,
    targetAmount: targetAmount,
    initialSavedAmount: initialSavedAmount,
    targetDate: targetDate,
    createdAt: createdAt,
    updatedAt: updatedAt,
    contributionTotal: total,
  );

  double get currentSaved => initialSavedAmount + contributionTotal;
  double get remainingAmount =>
      (targetAmount - currentSaved).clamp(0, double.infinity);
  double get progress => currentSaved / targetAmount;
  double get displayedProgress => progress.clamp(0, 1);

  GoalStatus statusAt(DateTime now) {
    if (currentSaved >= targetAmount) return GoalStatus.completed;
    final deadline = DateTime(
      targetDate.year,
      targetDate.month,
      targetDate.day,
    );
    final today = DateTime(now.year, now.month, now.day);
    if (deadline.isBefore(today)) return GoalStatus.overdue;
    return GoalStatus.active;
  }

  factory FinancialGoal.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) => FinancialGoal.fromMap(snapshot.id, snapshot.data() ?? {});

  factory FinancialGoal.fromMap(String id, Map<String, dynamic> data) {
    DateTime? date(Object? value) {
      if (value is Timestamp) return value.toDate();
      if (value is DateTime) return value;
      if (value is String) return DateTime.tryParse(value);
      return null;
    }

    final targetDate = date(data['targetDate']);
    if (targetDate == null) {
      throw const FormatException('Goal has an invalid target date.');
    }
    return FinancialGoal(
      id: id,
      name: data['name'] as String? ?? '',
      category: data['category'] as String?,
      targetAmount: (data['targetAmount'] as num?)?.toDouble() ?? 0,
      initialSavedAmount: (data['initialSavedAmount'] as num?)?.toDouble() ?? 0,
      targetDate: targetDate,
      createdAt: date(data['createdAt']),
      updatedAt: date(data['updatedAt']),
    );
  }

  Map<String, dynamic> toCreateMap() => {
    'name': name.trim(),
    if (category != null) 'category': category,
    'targetAmount': targetAmount,
    'initialSavedAmount': initialSavedAmount,
    'targetDate': Timestamp.fromDate(targetDate),
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  Map<String, dynamic> toUpdateMap() => {
    'name': name.trim(),
    'category': category,
    'targetAmount': targetAmount,
    'initialSavedAmount': initialSavedAmount,
    'targetDate': Timestamp.fromDate(targetDate),
    'updatedAt': FieldValue.serverTimestamp(),
  };
}
