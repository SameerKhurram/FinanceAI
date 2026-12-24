import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/utils/monthly_income_expense_history.dart';
import 'package:ai_finance_app/widgets/monthly_history_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FinanceTransaction _record(DateTime date, double amount, String type) =>
    FinanceTransaction(
      id: '$date-$amount-$type',
      amount: amount,
      description: 'Test record',
      category: type == TransactionType.income ? 'Salary' : 'Food',
      date: date,
      type: type,
    );

FinanceTransaction _income(DateTime date, double amount) =>
    _record(date, amount, TransactionType.income);
FinanceTransaction _expense(DateTime date, double amount) =>
    _record(date, amount, TransactionType.expense);

const _nowYear = 2027;
final _now = DateTime(_nowYear, 2, 10);

MonthlyIncomeExpenseHistory _history(List<FinanceTransaction> records) =>
    MonthlyIncomeExpenseHistory.fromTransactions(records, now: _now);

Future<void> _show(
  WidgetTester tester,
  List<FinanceTransaction> records, {
  bool loading = false,
  bool error = false,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: MonthlyHistoryCard(
          transactions: records,
          referenceDate: _now,
          isLoading: loading,
          hasError: error,
        ),
      ),
    ),
  ),
);

void main() {
  test('aggregates income, expenses and net by completed calendar month', () {
    final history = _history([
      _income(DateTime(2027, 1, 1), 5000),
      _income(DateTime(2027, 1, 31, 23, 59), 2000),
      _expense(DateTime(2027, 1, 10), 2500),
      _expense(DateTime(2026, 12, 31), 1000),
      _income(DateTime(2027, 2, 1), 9000),
      _expense(DateTime(2027, 3, 1), 500),
      _record(DateTime(2027, 1, 5), 99, 'unknown'),
    ]);
    final january = history.byMonth[DateTime(2027, 1)]!;
    expect(january.income, 7000);
    expect(january.expenses, 2500);
    expect(january.net, 4500);
    expect(january.recordCount, 3);
    expect(history.byMonth[DateTime(2027, 2)], isNull);
    expect(history.byMonth[DateTime(2027, 3)], isNull);
    expect(history.expenseChangePercent(DateTime(2027, 1)), 150);
  });

  test('income-only and expense-only months retain separate totals', () {
    final history = _history([
      _income(DateTime(2027, 1), 3000),
      _expense(DateTime(2026, 12), 1200),
    ]);
    expect(history.byMonth[DateTime(2027, 1)]!.expenses, 0);
    expect(history.byMonth[DateTime(2027, 1)]!.net, 3000);
    expect(history.byMonth[DateTime(2026, 12)]!.income, 0);
    expect(history.byMonth[DateTime(2026, 12)]!.net, -1200);
    expect(history.expenseChangePercent(DateTime(2027, 1)), -100);
  });

  test('zero, missing and invalid previous expenses have no percentage', () {
    final zero = _history([
      _income(DateTime(2026, 12), 1000),
      _expense(DateTime(2027, 1), 200),
    ]);
    expect(zero.expenseChangePercent(DateTime(2027, 1)), isNull);
    final missing = _history([_expense(DateTime(2027, 1), 200)]);
    expect(missing.expenseChangePercent(DateTime(2027, 1)), isNull);
    final invalid = _history([
      _expense(DateTime(2026, 12), double.nan),
      _expense(DateTime(2027, 1), 200),
    ]);
    expect(invalid.expenseChangePercent(DateTime(2027, 1)), isNull);
    expect(invalid.byMonth[DateTime(2026, 12)]!.invalidAmountCount, 1);
  });

  test('equal expenses and gaps use the previous calendar month', () {
    final history = _history([
      _expense(DateTime(2026, 10), 500),
      _expense(DateTime(2026, 12), 500),
      _expense(DateTime(2027, 1), 500),
    ]);
    expect(history.expenseChangePercent(DateTime(2027, 1)), 0);
    expect(history.expenseChangePercent(DateTime(2026, 12)), isNull);
  });

  testWidgets(
    'navigates across year boundaries without entering current month',
    (tester) async {
      await _show(tester, [
        _income(DateTime(2027, 1, 10), 5000),
        _expense(DateTime(2026, 12, 10), 1000),
        _expense(DateTime(2026, 10, 10), 500),
        _expense(DateTime(2027, 2, 1), 9000),
      ]);
      expect(find.text('January 2027'), findsOneWidget);
      expect(find.text('PKR 5,000'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Previous available month'));
      await tester.pump();
      expect(find.text('December 2026'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous available month'));
      await tester.pump();
      expect(find.text('October 2026'), findsOneWidget);
      final previous = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.chevron_left),
      );
      expect(previous.onPressed, isNull);
      await tester.tap(find.byTooltip('Next available month'));
      await tester.pump();
      expect(find.text('December 2026'), findsOneWidget);
      await tester.tap(find.byTooltip('Next available month'));
      await tester.pump();
      final next = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.chevron_right),
      );
      expect(next.onPressed, isNull);
    },
  );

  testWidgets('empty last month can navigate to older available records', (
    tester,
  ) async {
    await _show(tester, [_expense(DateTime(2026, 11), 100)]);
    expect(find.text('January 2027'), findsOneWidget);
    expect(
      find.text('No transactions recorded for January 2027.'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Previous available month'));
    await tester.pump();
    expect(find.text('November 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Next available month'));
    await tester.pump();
    expect(find.text('January 2027'), findsOneWidget);
  });

  testWidgets('comparison explains zero and missing previous months', (
    tester,
  ) async {
    await _show(tester, [
      _income(DateTime(2026, 12), 1000),
      _expense(DateTime(2027, 1), 200),
    ]);
    expect(
      find.textContaining(
        'No positive expenses were recorded in December 2026',
      ),
      findsOneWidget,
    );
    await _show(tester, [_expense(DateTime(2027, 1), 200)]);
    expect(
      find.text(
        'No transactions were recorded in December 2026 for comparison.',
      ),
      findsOneWidget,
    );
    await _show(tester, [
      _expense(DateTime(2026, 12), 200),
      _expense(DateTime(2027, 1), 200),
    ]);
    expect(
      find.text('Expenses were unchanged compared with December 2026.'),
      findsOneWidget,
    );
  });

  testWidgets('loading, error and no-history states are safe', (tester) async {
    await _show(tester, [], loading: true);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await _show(tester, [], error: true);
    expect(
      find.text('Unable to load monthly history. Please try again.'),
      findsOneWidget,
    );
    await _show(tester, []);
    expect(
      find.text('No completed months with transactions yet.'),
      findsOneWidget,
    );
  });

  testWidgets('updates totals when the supplied records change', (
    tester,
  ) async {
    await _show(tester, [_income(DateTime(2027, 1), 100)]);
    expect(find.text('PKR 100'), findsNWidgets(2));
    await _show(tester, [_income(DateTime(2027, 1), 200)]);
    expect(find.text('PKR 200'), findsNWidgets(2));
  });

  testWidgets('large amounts fit a narrow card', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: SingleChildScrollView(
                child: MonthlyHistoryCard(
                  referenceDate: _now,
                  transactions: [_income(DateTime(2027, 1), 1234567890123)],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Total Income'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
