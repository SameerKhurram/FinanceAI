import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/utils/monthly_spending_aggregator.dart';

FinanceTransaction tx(DateTime date, double amount, {String type = TransactionType.expense}) =>
    FinanceTransaction(id: '', amount: amount, description: 'test', category: 'Food', date: date, type: type);

void main() {
  final today = DateTime(2026, 3, 15);
  test('includes positive expenses, sums months, excludes income and invalid amounts', () {
    final months = MonthlySpendingAggregator.aggregate([
      tx(DateTime(2026, 1, 5), 1000),
      tx(DateTime(2026, 1, 9), 2500),
      tx(DateTime(2026, 2, 1), 3000),
      tx(DateTime(2026, 2, 2), 9000, type: TransactionType.income),
      tx(DateTime(2026, 2, 3), 0),
      tx(DateTime(2026, 2, 4), -20),
      tx(DateTime(2026, 2, 5), double.nan),
      tx(DateTime(2026, 2, 6), double.infinity),
    ], referenceDate: today);
    expect(months.map((m) => m.toJson()).toList(), [
      {'month': '2026-01', 'amount': 3500.0},
      {'month': '2026-02', 'amount': 3000.0},
    ]);
  });

  test('excludes current and future dates', () {
    final months = MonthlySpendingAggregator.aggregate([
      tx(DateTime(2026, 2, 28), 5),
      tx(DateTime(2026, 3, 1), 100),
      tx(DateTime(2026, 4, 1), 200),
    ], referenceDate: today);
    expect(months.map((m) => m.month), ['2026-02']);
  });

  test('sorts across year boundary and does not create missing months', () {
    final months = MonthlySpendingAggregator.aggregate([
      tx(DateTime(2026, 2, 1), 4),
      tx(DateTime(2025, 11, 1), 1),
      tx(DateTime(2026, 1, 1), 3),
      tx(DateTime(2025, 12, 1), 2),
    ], referenceDate: today);
    expect(months.map((m) => m.month), ['2025-11', '2025-12', '2026-01', '2026-02']);
    expect(MonthlySpendingAggregator.aggregate([
      tx(DateTime(2026, 1, 1), 1), tx(DateTime(2026, 2, 1), 2),
      tx(DateTime(2026, 4, 1), 3),
    ], referenceDate: DateTime(2026, 5)).map((m) => m.month),
      ['2026-01', '2026-02', '2026-04']);
  });

  test('empty input gives empty history', () {
    expect(MonthlySpendingAggregator.aggregate([], referenceDate: today), isEmpty);
  });
}
