import 'package:cloud_firestore/cloud_firestore.dart';

class GoalContribution {
  const GoalContribution({
    required this.id,
    required this.amount,
    required this.contributedAt,
    this.createdAt,
  });
  final String id;
  final double amount;
  final DateTime contributedAt;
  final DateTime? createdAt;

  factory GoalContribution.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) => GoalContribution.fromMap(doc.id, doc.data() ?? {});
  factory GoalContribution.fromMap(String id, Map<String, dynamic> data) {
    DateTime? parse(Object? value) {
      if (value is Timestamp) return value.toDate();
      if (value is DateTime) return value;
      return null;
    }

    final amount = (data['amount'] as num?)?.toDouble();
    final date = parse(data['contributedAt']);
    if (amount == null || !amount.isFinite || amount <= 0 || date == null) {
      throw const FormatException('Invalid goal contribution.');
    }
    return GoalContribution(
      id: id,
      amount: amount,
      contributedAt: date,
      createdAt: parse(data['createdAt']),
    );
  }
  Map<String, dynamic> toCreateMap() => {
    'amount': amount,
    'contributedAt': Timestamp.fromDate(contributedAt),
    'createdAt': FieldValue.serverTimestamp(),
  };
}
