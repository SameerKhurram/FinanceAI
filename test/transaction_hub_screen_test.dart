import 'dart:async';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/screens/add_expense_screen.dart';
import 'package:ai_finance_app/screens/csv_import_screen.dart';
import 'package:ai_finance_app/screens/main_navigation.dart';
import 'package:ai_finance_app/screens/sms_import_screen.dart';
import 'package:ai_finance_app/screens/transaction_history_screen.dart';
import 'package:ai_finance_app/screens/transaction_hub_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FinanceTransaction _transaction(String description, String type) =>
    FinanceTransaction(
      id: description,
      amount: 1200,
      description: description,
      category: type == TransactionType.income ? 'Salary' : 'Food',
      date: DateTime(2026, 10, 15),
      type: type,
    );

Future<void> _showHub(
  WidgetTester tester,
  Stream<List<FinanceTransaction>> stream,
) async {
  await tester.pumpWidget(
    MaterialApp(home: TransactionHubScreen(transactionsStream: stream)),
  );
}

void main() {
  testWidgets('hub displays actions and loading then empty state', (
    tester,
  ) async {
    final controller = StreamController<List<FinanceTransaction>>();
    await _showHub(tester, controller.stream);
    expect(find.text('Records'), findsOneWidget);
    expect(find.text('Manage your transactions in one place.'), findsOneWidget);
    expect(find.text('Scan SMS'), findsOneWidget);
    expect(find.text('Import CSV'), findsOneWidget);
    expect(find.text('Add manually'), findsOneWidget);
    controller.add([]);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('No transactions yet.'), 200);
    expect(find.text('No transactions yet.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(controller.close());
  });

  for (final route in <(String, Type)>[
    ('Scan SMS', SmsImportScreen),
    ('Import CSV', CsvImportScreen),
    ('Add manually', AddExpenseScreen),
    ('View History', TransactionHistoryScreen),
  ]) {
    testWidgets('${route.$1} opens its existing screen and back returns', (
      tester,
    ) async {
      await _showHub(tester, Stream.value([]));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(route.$1));
      await tester.tap(find.text(route.$1));
      await tester.pumpAndSettle();
      expect(find.byType(route.$2), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TransactionHubScreen), findsOneWidget);
      expect(find.text('Scan SMS'), findsOneWidget);
    });
  }

  testWidgets('preview and history share the live transaction stream', (
    tester,
  ) async {
    var listens = 0;
    final controller = StreamController<List<FinanceTransaction>>(
      onListen: () => listens++,
    );
    await _showHub(tester, controller.stream);
    controller.add([
      _transaction('Salary payment', TransactionType.income),
      _transaction('Groceries', TransactionType.expense),
    ]);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Groceries'), 200);
    expect(find.text('Salary payment'), findsOneWidget);
    expect(find.textContaining('Income · Salary'), findsOneWidget);
    expect(find.textContaining('Expense · Food'), findsOneWidget);
    expect(find.textContaining('+ PKR 1,200'), findsOneWidget);
    expect(find.textContaining('- PKR 1,200'), findsOneWidget);
    await tester.ensureVisible(find.text('View History'));
    await tester.tap(find.text('View History'));
    await tester.pumpAndSettle();
    expect(find.text('Transaction History'), findsOneWidget);
    expect(find.text('Groceries'), findsOneWidget);
    controller.add([_transaction('New expense', TransactionType.expense)]);
    await tester.pumpAndSettle();
    expect(find.text('New expense'), findsOneWidget);
    expect(listens, 1);
    await tester.pumpWidget(const SizedBox());
    unawaited(controller.close());
  });

  testWidgets('stream errors show a safe message', (tester) async {
    await _showHub(tester, Stream.error(StateError('test error')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Unable to load transactions. Please try again.'),
      200,
    );
    expect(
      find.text('Unable to load transactions. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('test error'), findsNothing);
  });

  testWidgets('Add and other tabs remain selectable on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MainNavigation(
          otherScreens: List.generate(
            6,
            (index) => Center(child: Text('Tab $index')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
          .currentIndex,
      1,
    );
    expect(find.byType(TransactionHubScreen), findsOneWidget);
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
          .currentIndex,
      3,
    );
    expect(find.text('Tab 2'), findsOneWidget);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Tab 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
