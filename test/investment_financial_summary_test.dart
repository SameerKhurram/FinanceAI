import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/utils/investment_financial_summary.dart';
import 'package:flutter_test/flutter_test.dart';

FinanceTransaction tx(
  String id,
  DateTime date,
  double amount, {
  String type = TransactionType.expense,
  String category = 'Other',
}) => FinanceTransaction(
  id: id,
  amount: amount,
  description: id,
  category: category,
  date: date,
  type: type,
);

void main() {
  test('sums income only and expense only by transaction type', () {
    final month = DateTime(2026, 11, 8);
    final income = InvestmentFinancialSummary.fromTransactions([
      tx(
        'salary',
        DateTime(2026, 11, 1),
        100000,
        type: TransactionType.income,
        category: 'Other',
      ),
    ], referenceDate: month);
    expect(income.income, 100000);
    expect(income.expenses, 0);

    final expenses = InvestmentFinancialSummary.fromTransactions([
      tx('food', DateTime(2026, 11, 2), 25000, category: 'Food'),
      tx('legacy', DateTime(2026, 11, 3), 5000, category: 'Transfer'),
    ], referenceDate: month);
    expect(expenses.income, 0);
    expect(expenses.expenses, 30000);
  });

  test('mixed records sum once and exclude dates outside month boundaries', () {
    final summary = InvestmentFinancialSummary.fromTransactions([
      tx(
        'month-start',
        DateTime(2026, 11, 1),
        10000,
        type: TransactionType.income,
      ),
      tx('month-end', DateTime(2026, 11, 30, 23, 59), 3000),
      tx(
        'previous',
        DateTime(2026, 10, 31, 23, 59),
        900000,
        type: TransactionType.income,
      ),
      tx('next', DateTime(2026, 12, 1), 900000),
    ], referenceDate: DateTime(2026, 11, 16));
    expect(summary.income, 10000);
    expect(summary.expenses, 3000);
    expect(summary.surplus, 7000);
    expect(summary.transactionCount, 2);
  });

  test('December reference handles January boundary', () {
    final summary = InvestmentFinancialSummary.fromTransactions([
      tx('december', DateTime(2026, 12, 31), 500, type: TransactionType.income),
      tx('january', DateTime(2027, 1, 1), 900),
    ], referenceDate: DateTime(2026, 12, 15));
    expect(summary.income, 500);
    expect(summary.expenses, 0);
  });

  test('missing legacy type remains expense and empty list is zero', () {
    final legacy = FinanceTransaction.fromMap('legacy', {
      'amount': 120,
      'description': 'Old expense',
      'category': 'Education',
      'date': DateTime(2026, 11, 4),
    });
    final summary = InvestmentFinancialSummary.fromTransactions([
      legacy,
    ], referenceDate: DateTime(2026, 11, 16));
    expect(legacy.isExpense, isTrue);
    expect(summary.expenses, 120);
    expect(summary.income, 0);

    final empty = InvestmentFinancialSummary.fromTransactions(
      [],
      referenceDate: DateTime(2026, 11),
    );
    expect(empty.isEmpty, isTrue);
    expect(empty.surplus, 0);
  });

  test('zero and deficit surplus are represented without clamping', () {
    final zero = InvestmentFinancialSummary.fromTransactions([
      tx('in', DateTime(2026, 11, 1), 50, type: TransactionType.income),
      tx('out', DateTime(2026, 11, 2), 50),
    ], referenceDate: DateTime(2026, 11));
    final deficit = InvestmentFinancialSummary.fromTransactions([
      tx('in', DateTime(2026, 11, 1), 10, type: TransactionType.income),
      tx('out', DateTime(2026, 11, 2), 50),
    ], referenceDate: DateTime(2026, 11));
    expect(zero.surplus, 0);
    expect(deficit.surplus, -40);
  });

  test('non-positive and non-finite amounts are ignored', () {
    final summary = InvestmentFinancialSummary.fromTransactions([
      tx('zero', DateTime(2026, 11, 1), 0),
      tx('negative', DateTime(2026, 11, 2), -5),
      tx('nan', DateTime(2026, 11, 3), double.nan),
      tx('infinity', DateTime(2026, 11, 4), double.infinity),
      tx('valid', DateTime(2026, 11, 5), 10),
    ], referenceDate: DateTime(2026, 11));
    expect(summary.expenses, 10);
    expect(summary.transactionCount, 1);
  });
}
