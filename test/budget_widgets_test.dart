import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/models/category_budget.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/screens/add_edit_budget_screen.dart';
import 'package:ai_finance_app/screens/budget_screen.dart';
import 'package:ai_finance_app/services/budget_service.dart';
import 'package:ai_finance_app/utils/budget_calculator.dart';
import 'package:ai_finance_app/utils/budget_validator.dart';
import 'package:ai_finance_app/widgets/budget_card.dart';

const foodBudget = CategoryBudget(
  id: '2026_10_Food',
  category: 'Food',
  limit: 20000,
  month: 10,
  year: 2026,
);

class _Firestore extends Fake implements FirebaseFirestore {}

class _Auth extends Fake implements FirebaseAuth {}

// Only isolates UI interactions; production Firestore behavior is not mocked as a test result.
class _RecordingBudgetService extends BudgetService {
  _RecordingBudgetService()
    : super(firestore: _Firestore(), firebaseAuth: _Auth());
  CategoryBudget? created;
  CategoryBudget? updated;
  CategoryBudget? deleted;
  String? failure;

  @override
  Future<String> createBudget(CategoryBudget budget) async {
    if (failure != null) throw BudgetServiceException(failure!);
    created = budget;
    return budget.deterministicId;
  }

  @override
  Future<void> updateBudget(CategoryBudget budget) async {
    if (failure != null) throw BudgetServiceException(failure!);
    updated = budget;
  }

  @override
  Future<void> deleteBudget(CategoryBudget budget) async {
    if (failure != null) throw BudgetServiceException(failure!);
    deleted = budget;
  }
}

FinanceTransaction _expense(double amount) => FinanceTransaction(
  id: 'expense',
  amount: amount,
  description: 'Food expense',
  category: 'Food',
  date: DateTime(2026, 10, 15),
  type: TransactionType.expense,
);

void main() {
  testWidgets('legacy budget edit form displays its stored category', (
    tester,
  ) async {
    const legacy = CategoryBudget(
      id: '2026_10_Education',
      category: 'Education',
      limit: 1000,
      month: 10,
      year: 2026,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AddEditBudgetScreen(
          selectedMonth: DateTime(2026, 10),
          existingBudget: legacy,
          budgetService: _RecordingBudgetService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Education'), findsOneWidget);
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .initialValue,
      'Education',
    );
  });
  testWidgets('empty month shows real zero summary and create action', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BudgetScreen(
          initialMonth: DateTime(2026, 10),
          budgetsStream: Stream.value([]),
          transactionsStream: Stream.value([]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('No budgets set for October 2026.'),
      200,
    );
    expect(find.text('No budgets set for October 2026.'), findsOneWidget);
    expect(find.text('Total Monthly Spending: '), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Add Budget'), 200);
    expect(find.text('Add Budget'), findsOneWidget);
    expect(find.byType(BudgetCard), findsNothing);
  });

  testWidgets('loading is visible until streams supply data', (tester) async {
    final transactions = StreamController<List<FinanceTransaction>>.broadcast();
    await tester.pumpWidget(
      MaterialApp(
        home: BudgetScreen(
          budgetsStream: Stream.value([]),
          transactionsStream: transactions.stream,
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await transactions.close();
  });

  for (final transactionError in [true, false]) {
    testWidgets(
      '${transactionError ? 'transaction' : 'budget'} stream failure has feedback and retry',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: BudgetScreen(
              budgetsStream: transactionError
                  ? Stream.value([])
                  : Stream.error(
                      const BudgetServiceException('Budget permission denied.'),
                    ),
              transactionsStream: transactionError
                  ? Stream.error(Exception('offline'))
                  : Stream.value([]),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            transactionError
                ? 'Unable to load expenses. Please try again.'
                : 'Budget permission denied.',
          ),
          findsOneWidget,
        );
        expect(find.text('Retry'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'one stream per source updates cards after expense and budget changes',
    (tester) async {
      var budgetListens = 0;
      var transactionListens = 0;
      final budgets = StreamController<List<CategoryBudget>>.broadcast(
        onListen: () => budgetListens++,
      );
      final transactions = StreamController<List<FinanceTransaction>>.broadcast(
        onListen: () => transactionListens++,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: BudgetScreen(
            initialMonth: DateTime(2026, 10),
            budgetsStream: budgets.stream,
            transactionsStream: transactions.stream,
          ),
        ),
      );
      transactions.add([_expense(16000)]);
      await tester.pump();
      budgets.add([foodBudget]);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byType(BudgetCard), 250);
      expect(find.textContaining('80.0% used · Near Limit'), findsOneWidget);
      transactions.add([_expense(23000)]);
      await tester.pumpAndSettle();
      expect(find.textContaining('115.0% used · Exceeded'), findsOneWidget);
      budgets.add([foodBudget.copyWith(limit: 30000)]);
      await tester.pumpAndSettle();
      expect(find.textContaining('On Track'), findsOneWidget);
      budgets.add([]);
      await tester.pumpAndSettle();
      expect(find.byType(BudgetCard), findsNothing);
      expect(budgetListens, 1);
      expect(transactionListens, 1);
      await tester.pumpWidget(const SizedBox());
      await budgets.close();
      await transactions.close();
    },
  );

  testWidgets('month navigation updates budgets across year boundary', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BudgetScreen(
          initialMonth: DateTime(2026, 12),
          budgetsStream: Stream.value([
            const CategoryBudget(
              id: '2026_12_Food',
              category: 'Food',
              limit: 20000,
              month: 12,
              year: 2026,
            ),
          ]),
          transactionsStream: Stream.value([]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byType(BudgetCard), 200);
    expect(find.byType(BudgetCard), findsOneWidget);
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('January 2027'), findsOneWidget);
    expect(find.byType(BudgetCard), findsNothing);
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.byType(BudgetCard), findsOneWidget);
  });

  testWidgets('exceeded card clamps progress and displays overspend', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BudgetCard(
            progress: const BudgetProgress(budget: foodBudget, spent: 25000),
            onEdit: () {},
            onDelete: () {},
          ),
        ),
      ),
    );
    expect(find.text('125.0% used · Exceeded'), findsOneWidget);
    expect(find.text('Exceeded by PKR 5,000'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      1,
    );
  });

  testWidgets(
    'add form validates input and omits existing and uncategorized choices',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AddEditBudgetScreen(
            selectedMonth: DateTime(2026, 10),
            existingCategories: const {'Food'},
          ),
        ),
      );
      await tester.tap(find.text('Create Budget'));
      await tester.pumpAndSettle();
      expect(find.text('Budget limit is required.'), findsOneWidget);
      expect(find.text('Please select a category.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '-500');
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField))
            .controller
            ?.text,
        '',
      );
      await tester.enterText(find.byType(TextFormField), '0');
      await tester.tap(find.text('Create Budget'));
      await tester.pumpAndSettle();
      expect(
        find.text('Budget limit must be greater than zero.'),
        findsOneWidget,
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('Food'), findsNothing);
      expect(find.text('Uncategorized'), findsNothing);
      expect(find.text('Travel'), findsWidgets);
    },
  );

  testWidgets('all budgeted categories have explanatory empty add state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AddEditBudgetScreen(
          selectedMonth: DateTime(2026, 10),
          existingCategories: BudgetValidator.selectableCategories.toSet(),
        ),
      ),
    );
    expect(
      find.text('All categories already have budgets for October 2026.'),
      findsOneWidget,
    );
    expect(find.text('Create Budget'), findsNothing);
  });

  testWidgets(
    'edit keeps category and period fixed and submits changed limit',
    (tester) async {
      final service = _RecordingBudgetService();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                child: const Text('Open edit'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AddEditBudgetScreen(
                      selectedMonth: DateTime(2026, 11),
                      existingBudget: foodBudget,
                      budgetService: service,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open edit'));
      await tester.pumpAndSettle();
      expect(find.text('October 2026'), findsOneWidget);
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byType(DropdownButtonFormField<String>),
            )
            .onChanged,
        isNull,
      );
      await tester.enterText(find.byType(TextFormField), '25000');
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      expect(service.updated?.id, foodBudget.id);
      expect(service.updated?.category, 'Food');
      expect(service.updated?.month, 10);
      expect(service.updated?.year, 2026);
      expect(service.updated?.limit, 25000);
      expect(find.text('Open edit'), findsOneWidget);
      expect(find.byType(AddEditBudgetScreen), findsNothing);
    },
  );

  testWidgets('create submits canonical category, limit and selected month', (
    tester,
  ) async {
    final service = _RecordingBudgetService();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('Open add'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AddEditBudgetScreen(
                    selectedMonth: DateTime(2027, 1),
                    budgetService: service,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open add'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Food').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '20000');
    await tester.tap(find.text('Create Budget'));
    await tester.pumpAndSettle();
    expect(service.created?.category, 'Food');
    expect(service.created?.limit, 20000);
    expect(service.created?.month, 1);
    expect(service.created?.year, 2027);
    expect(service.created?.deterministicId, '2027_01_Food');
    expect(find.byType(AddEditBudgetScreen), findsNothing);
    expect(find.text('Open add'), findsOneWidget);
  });

  testWidgets('save failure remains visible with entered values retained', (
    tester,
  ) async {
    final service = _RecordingBudgetService()
      ..failure = 'Network error. Please try again.';
    await tester.pumpWidget(
      MaterialApp(
        home: AddEditBudgetScreen(
          selectedMonth: DateTime(2026, 10),
          existingBudget: foodBudget,
          budgetService: service,
        ),
      ),
    );
    await tester.enterText(find.byType(TextFormField), '25000');
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
    expect(find.text('Network error. Please try again.'), findsOneWidget);
    expect(find.byType(AddEditBudgetScreen), findsOneWidget);
    expect(find.text('25000'), findsOneWidget);
  });

  testWidgets('delete requires confirmation before calling budget service', (
    tester,
  ) async {
    final service = _RecordingBudgetService();
    await tester.pumpWidget(
      MaterialApp(
        home: BudgetScreen(
          initialMonth: DateTime(2026, 10),
          budgetsStream: Stream.value([foodBudget]),
          transactionsStream: Stream.value([]),
          budgetService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byType(BudgetCard), 250);
    await tester.ensureVisible(find.byTooltip('Manage Food budget'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Manage Food budget'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(service.deleted, isNull);
    expect(
      find.textContaining('Your transactions will remain.'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(service.deleted, foodBudget);
  });
}
