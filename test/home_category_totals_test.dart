import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/screens/home_screen.dart';
import 'package:ai_finance_app/utils/investment_financial_summary.dart';
import 'package:flutter_test/flutter_test.dart';

FinanceTransaction _transaction(
  String id,
  DateTime date,
  double amount, {
  String type = TransactionType.expense,
  String category = 'Food',
}) => FinanceTransaction(
  id: id,
  amount: amount,
  description: id,
  category: category,
  date: date,
  type: type,
);

void main() {
  test('current-month total counts expense records and excludes income', () {
    final reference = DateTime(2026, 11, 15, 12);
    final transactions = [
      _transaction('first', DateTime(2026, 11, 1), 10000),
      _transaction('today', DateTime(2026, 11, 15, 10), 2000),
      _transaction(
        'income',
        DateTime(2026, 11, 10),
        50000,
        type: TransactionType.income,
      ),
    ];

    expect(monthlyExpenseTotal(transactions, reference), 12000);
  });

  test('today expense is included in the current-month total', () {
    final reference = DateTime(2026, 11, 15, 18);
    final today = _transaction('today', DateTime(2026, 11, 15, 8), 2000);

    expect(monthlyExpenseTotal([today], reference), 2000);
  });

  test(
    'first and last current-month dates are included, next month excluded',
    () {
      final reference = DateTime(2026, 11, 15);
      final transactions = [
        _transaction('month-start', DateTime(2026, 11, 1), 1000),
        _transaction('month-end', DateTime(2026, 11, 30, 23, 59), 3000),
        _transaction('next-start', DateTime(2026, 12, 1), 2000),
        _transaction('future-month', DateTime(2027, 1, 5), 8000),
        _transaction('previous-month', DateTime(2026, 10, 31, 23, 59), 9000),
      ];

      expect(monthlyExpenseTotal(transactions, reference), 4000);
      expect(monthlyExpenseCategoryTotals(transactions, reference), {
        'Food': 4000,
      });
    },
  );

  test(
    'December month boundary excludes January and handles year rollover',
    () {
      final transactions = [
        _transaction('december-first', DateTime(2026, 12, 1), 1200),
        _transaction('december-last', DateTime(2026, 12, 31, 23, 59), 800),
        _transaction('january-first', DateTime(2027, 1, 1), 2000),
      ];

      expect(monthlyExpenseTotal(transactions, DateTime(2026, 12, 15)), 2000);
    },
  );

  test(
    'valid dashboard monthly total matches the existing chatbot calculator',
    () {
      final reference = DateTime(2026, 11, 15, 12);
      final transactions = [
        _transaction('start', DateTime(2026, 11, 1), 10000),
        _transaction('today', DateTime(2026, 11, 15), 2000),
        _transaction('end', DateTime(2026, 11, 30, 23, 59), 3000),
        _transaction(
          'income',
          DateTime(2026, 11, 3),
          50000,
          type: TransactionType.income,
        ),
        _transaction('previous', DateTime(2026, 10, 31, 23, 59), 7000),
        _transaction('next', DateTime(2026, 12, 1), 2000),
      ];
      final chatbotSummary = InvestmentFinancialSummary.fromTransactions(
        transactions,
        referenceDate: reference,
      );

      expect(
        monthlyExpenseTotal(transactions, reference),
        chatbotSummary.expenses,
      );
      expect(monthlyExpenseTotal(transactions, reference), 15000);
    },
  );

  test(
    'legacy category totals still separate categories and exclude income',
    () {
      final reference = DateTime(2026, 10, 15);
      final totals = monthlyExpenseCategoryTotals([
        _transaction('other', DateTime(2026, 10, 15), 100, category: 'Other'),
        _transaction(
          'education',
          DateTime(2026, 10, 15),
          200,
          category: 'Education',
        ),
        _transaction(
          'transfer',
          DateTime(2026, 10, 15),
          300,
          category: 'Transfer',
        ),
        _transaction(
          'uncategorized',
          DateTime(2026, 10, 15),
          400,
          category: 'Uncategorized',
        ),
        _transaction(
          'income',
          DateTime(2026, 10, 15),
          500,
          type: TransactionType.income,
        ),
        _transaction('next-month', DateTime(2026, 11, 1), 600),
      ], reference);

      expect(totals, {
        'Other': 100,
        'Education': 200,
        'Transfer': 300,
        'Uncategorized': 400,
      });
    },
  );
}
