import '../models/finance_transaction.dart';

class MonthlySpending {
  const MonthlySpending({required this.month, required this.amount});

  final String month;
  final double amount;

  Map<String, Object> toJson() => {'month': month, 'amount': amount};
}

class MonthlySpendingAggregator {
  static List<MonthlySpending> aggregate(
    Iterable<FinanceTransaction> transactions, {
    DateTime? referenceDate,
  }) {
    final today = referenceDate ?? DateTime.now();
    final currentMonth = DateTime(today.year, today.month);
    final totals = <DateTime, double>{};
    for (final transaction in transactions) {
      final amount = transaction.amount;
      final date = transaction.date;
      if (!transaction.isExpense || !amount.isFinite || amount <= 0 ||
          date.year < 2000 || date.year > 9999) {
        continue;
      }
      final month = DateTime(date.year, date.month);
      if (!month.isBefore(currentMonth)) continue;
      totals[month] = (totals[month] ?? 0) + amount;
    }
    final months = totals.keys.toList()..sort();
    return months.map((month) => MonthlySpending(
      month: '${month.year.toString().padLeft(4, '0')}-${month.month.toString().padLeft(2, '0')}',
      amount: totals[month]!,
    )).toList(growable: false);
  }
}
