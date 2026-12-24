import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/finance_transaction.dart';

/// Explainable rule for identifying unusually large category expenses.
class UnusualSpendingDetector {
  const UnusualSpendingDetector({
    this.lookback = const Duration(days: 90),
    this.minimumHistoryCount = 5,
    this.minimumAmount = 5000,
    this.multipleOfMedian = 2,
  });

  final Duration lookback;
  final int minimumHistoryCount;
  final double minimumAmount;
  final double multipleOfMedian;

  bool isUnusual({
    required FinanceTransaction transaction,
    required Iterable<Map<String, dynamic>> history,
  }) {
    if (!transaction.isExpense ||
        !_validAmount(transaction.amount) ||
        transaction.category.trim().isEmpty) {
      return false;
    }

    final category = _normalizeCategory(transaction.category);
    final cutoff = transaction.date.subtract(lookback);
    final amounts = <double>[];
    for (final record in history) {
      if (record['type'] != TransactionType.expense ||
          record['id'] == transaction.id ||
          record['category'] is! String ||
          _normalizeCategory(record['category'] as String) != category) {
        continue;
      }
      final amount = _number(record['amount']);
      final date = _date(record['date']);
      if (amount == null ||
          date == null ||
          date.isBefore(cutoff) ||
          date.isAfter(transaction.date)) {
        continue;
      }
      amounts.add(amount);
    }

    if (amounts.length < minimumHistoryCount ||
        transaction.amount < minimumAmount) {
      return false;
    }
    amounts.sort();
    final middle = amounts.length ~/ 2;
    final median = amounts.length.isOdd
        ? amounts[middle]
        : (amounts[middle - 1] + amounts[middle]) / 2;
    return transaction.amount >= median * multipleOfMedian;
  }

  static String _normalizeCategory(String category) =>
      category.trim().toLowerCase();

  static bool _validAmount(double value) => value.isFinite && value > 0;

  static double? _number(Object? value) {
    if (value is! num) return null;
    final amount = value.toDouble();
    return _validAmount(amount) ? amount : null;
  }

  static DateTime? _date(Object? value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }
}
