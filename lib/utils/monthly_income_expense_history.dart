import '../models/finance_transaction.dart';

class MonthlyIncomeExpenseTotals {
  const MonthlyIncomeExpenseTotals({
    required this.income,
    required this.expenses,
    required this.recordCount,
    required this.invalidAmountCount,
  });

  final double income;
  final double expenses;
  final int recordCount;
  final int invalidAmountCount;
  double get net => income - expenses;
}

/// Calendar months use the same date fields as the Home dashboard.
class MonthlyIncomeExpenseHistory {
  const MonthlyIncomeExpenseHistory._(this.byMonth, this.lastCompletedMonth);

  final Map<DateTime, MonthlyIncomeExpenseTotals> byMonth;
  final DateTime lastCompletedMonth;

  static DateTime monthOf(DateTime date) => DateTime(date.year, date.month);

  factory MonthlyIncomeExpenseHistory.fromTransactions(
    Iterable<FinanceTransaction> transactions, {
    required DateTime now,
  }) {
    final currentMonth = monthOf(now);
    final lastCompleted = DateTime(now.year, now.month - 1);
    final buckets = <DateTime, _MonthBucket>{};
    for (final transaction in transactions) {
      if (!transaction.isIncome && !transaction.isExpense) continue;
      final month = monthOf(transaction.date);
      if (!month.isBefore(currentMonth)) continue;
      final bucket = buckets.putIfAbsent(month, _MonthBucket.new);
      bucket.count++;
      if (!transaction.amount.isFinite) {
        bucket.invalid++;
      } else if (transaction.isIncome) {
        bucket.income += transaction.amount;
      } else {
        bucket.expenses += transaction.amount;
      }
    }
    return MonthlyIncomeExpenseHistory._(
      Map.unmodifiable({
        for (final entry in buckets.entries) entry.key: entry.value.totals,
      }),
      lastCompleted,
    );
  }

  /// Include last month as the initial view even if it has no records.
  /// Other navigation stops are months with recorded transactions.
  List<DateTime> get navigationMonths =>
      ({lastCompletedMonth, ...byMonth.keys}.toList()..sort());

  double? expenseChangePercent(DateTime selected) {
    final current = byMonth[monthOf(selected)];
    final previous = byMonth[DateTime(selected.year, selected.month - 1)];
    if (current == null ||
        previous == null ||
        current.invalidAmountCount > 0 ||
        previous.invalidAmountCount > 0 ||
        previous.expenses <= 0) {
      return null;
    }
    return (current.expenses - previous.expenses) / previous.expenses * 100;
  }
}

class _MonthBucket {
  double income = 0;
  double expenses = 0;
  int count = 0;
  int invalid = 0;

  MonthlyIncomeExpenseTotals get totals => MonthlyIncomeExpenseTotals(
    income: income,
    expenses: expenses,
    recordCount: count,
    invalidAmountCount: invalid,
  );
}
