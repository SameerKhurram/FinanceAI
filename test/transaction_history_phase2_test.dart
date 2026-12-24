import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/screens/transaction_history_screen.dart';
import 'package:ai_finance_app/services/transaction_service.dart';
import 'package:ai_finance_app/widgets/transaction_list_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Service implements TransactionService {
  String? deleted;
  @override
  Future<void> deleteTransaction(String id) async {
    deleted = id;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

FinanceTransaction _tx(String id, String type, String category) =>
    FinanceTransaction(
      id: id,
      amount: 5000,
      description: id,
      category: category,
      date: DateTime(2026, 10, 1),
      type: type,
    );

Future<void> _show(
  WidgetTester tester,
  List<FinanceTransaction> transactions,
  _Service service,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: TransactionHistoryScreen(
        transactionsStream: Stream.value(transactions),
        transactionService: service,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('legacy expense categories display their stored names safely', (tester) async {
    await _show(tester, [
      _tx('education', TransactionType.expense, 'Education'),
      _tx('transfer', TransactionType.expense, 'Transfer'),
      _tx('uncategorized', TransactionType.expense, 'Uncategorized'),
      _tx('other', TransactionType.expense, 'Other'),
    ], _Service());
    for (final category in ['Education', 'Transfer', 'Uncategorized', 'Other']) {
      expect(find.textContaining('Expense · $category'), findsOneWidget);
    }
  });
  testWidgets(
    'All, Expenses, Income filter valid types and keep stream order',
    (tester) async {
      final service = _Service();
      await _show(tester, [
        _tx('salary', TransactionType.income, 'Salary'),
        _tx('dinner', TransactionType.expense, 'Food'),
        _tx('legacy', 'abc', 'Other'),
      ], service);
      expect(find.text('salary'), findsOneWidget);
      expect(find.text('dinner'), findsOneWidget);
      expect(find.text('legacy'), findsNothing);
      final tiles = tester
          .widgetList<TransactionListTile>(find.byType(TransactionListTile))
          .toList();
      expect(tiles.map((tile) => tile.transaction.id), ['salary', 'dinner']);
      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      expect(find.text('dinner'), findsOneWidget);
      expect(find.text('salary'), findsNothing);
      await tester.tap(find.text('Income'));
      await tester.pumpAndSettle();
      expect(find.text('salary'), findsOneWidget);
      expect(find.text('dinner'), findsNothing);
    },
  );

  testWidgets('amount and category presentation distinguish valid types', (
    tester,
  ) async {
    await _show(tester, [
      _tx('salary', TransactionType.income, 'Salary'),
      _tx('dinner', TransactionType.expense, 'Food'),
    ], _Service());
    expect(find.textContaining('+ PKR 5,000'), findsOneWidget);
    expect(find.textContaining('- PKR 5,000'), findsOneWidget);
    expect(find.textContaining('Income · Salary'), findsOneWidget);
    expect(find.textContaining('Expense · Food'), findsOneWidget);
    final incomeTile = tester.widget<TransactionListTile>(
      find.byType(TransactionListTile).first,
    );
    expect(incomeTile.transaction.isIncome, isTrue);
    final icon = tester.widget<Icon>(
      find
          .descendant(
            of: find.byType(TransactionListTile).first,
            matching: find.byType(Icon),
          )
          .first,
    );
    expect(icon.icon, Icons.account_balance_wallet_outlined);
  });

  testWidgets('invalid type has neutral amount and icon', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransactionListTile(transaction: _tx('legacy', 'abc', 'Other')),
        ),
      ),
    );
    expect(find.text('PKR 5,000'), findsOneWidget);
    expect(find.textContaining('Unknown type'), findsOneWidget);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);
  });

  testWidgets('filtered empty states are distinct', (tester) async {
    await _show(tester, [], _Service());
    expect(find.text('No transactions yet.'), findsOneWidget);
    await tester.tap(find.text('Expenses'));
    await tester.pumpAndSettle();
    expect(find.text('No expenses yet.'), findsOneWidget);
    await tester.tap(find.text('Income'));
    await tester.pumpAndSettle();
    expect(find.text('No income yet.'), findsOneWidget);
  });

  testWidgets('income delete wording and action are transaction neutral', (
    tester,
  ) async {
    final service = _Service();
    await _show(tester, [
      _tx('salary', TransactionType.income, 'Salary'),
    ], service);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete transaction?'), findsOneWidget);
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(service.deleted, 'salary');
    expect(find.text('Transaction deleted.'), findsOneWidget);
  });
}
