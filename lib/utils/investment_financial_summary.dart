import '../models/finance_transaction.dart';

class InvestmentFinancialSummary {
  const InvestmentFinancialSummary({
    required this.income,
    required this.expenses,
    required this.transactionCount,
  });

  final double income;
  final double expenses;
  final int transactionCount;

  double get surplus => income - expenses;
  bool get isEmpty => transactionCount == 0;

  factory InvestmentFinancialSummary.fromTransactions(
    Iterable<FinanceTransaction> transactions, {
    DateTime? referenceDate,
  }) {
    final now = referenceDate ?? DateTime.now();
    final monthStart = DateTime(now.year, now.month);
    final nextMonthStart = DateTime(now.year, now.month + 1);
    var income = 0.0;
    var expenses = 0.0;
    var count = 0;

    for (final transaction in transactions) {
      if (transaction.date.isBefore(monthStart) ||
          !transaction.date.isBefore(nextMonthStart) ||
          !transaction.amount.isFinite ||
          transaction.amount <= 0) {
        continue;
      }
      if (transaction.isIncome) {
        income += transaction.amount;
        count++;
      } else if (transaction.isExpense) {
        expenses += transaction.amount;
        count++;
      }
    }

    return InvestmentFinancialSummary(
      income: income,
      expenses: expenses,
      transactionCount: count,
    );
  }
}
