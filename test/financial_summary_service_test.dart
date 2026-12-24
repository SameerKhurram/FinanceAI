import 'dart:convert';

import 'package:ai_finance_app/models/category_budget.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/models/goal_contribution.dart';
import 'package:ai_finance_app/services/financial_summary_service.dart';
import 'package:flutter_test/flutter_test.dart';

FinanceTransaction transaction(
  String id,
  DateTime date,
  double amount, {
  String type = TransactionType.expense,
  String category = 'Food',
  String description = 'private transaction description',
  String? merchant = 'Private Merchant',
  String? rawText = 'Private SMS content',
}) => FinanceTransaction(
  id: id,
  amount: amount,
  description: description,
  category: category,
  date: date,
  type: type,
  merchant: merchant,
  rawText: rawText,
);

CategoryBudget budget({String category = 'Food', double limit = 20000}) =>
    CategoryBudget(
      id: 'private-budget-document-id',
      category: category,
      limit: limit,
      month: 11,
      year: 2026,
    );

FinancialGoal goal({
  double target = 50000,
  double initiallySaved = 5000,
  String id = 'private-goal-id',
  String name = 'Private goal name',
}) => FinancialGoal(
  id: id,
  name: name,
  category: 'Emergency Fund',
  targetAmount: target,
  initialSavedAmount: initiallySaved,
  targetDate: DateTime(2027, 3, 1),
);

GoalContribution contribution(double amount) => GoalContribution(
  id: 'private-contribution-id',
  amount: amount,
  contributedAt: DateTime(2026, 11, 10),
);

class FakeDataSource implements FinancialSummaryDataSource {
  List<FinanceTransaction> transactions = [];
  List<CategoryBudget> budgets = [];
  List<FinancialGoal> goals = [];
  final Map<String, List<GoalContribution>> contributions = {};
  Object? transactionError;
  Object? budgetError;
  Object? goalError;
  final Set<String> contributionErrors = {};
  int transactionLoads = 0;
  int budgetLoads = 0;
  int goalLoads = 0;
  int contributionLoads = 0;

  @override
  Future<List<FinanceTransaction>> loadTransactions() async {
    transactionLoads++;
    if (transactionError != null) throw transactionError!;
    return transactions;
  }

  @override
  Future<List<CategoryBudget>> loadBudgets() async {
    budgetLoads++;
    if (budgetError != null) throw budgetError!;
    return budgets;
  }

  @override
  Future<List<FinancialGoal>> loadGoals() async {
    goalLoads++;
    if (goalError != null) throw goalError!;
    return goals;
  }

  @override
  Future<List<GoalContribution>> loadContributions(String goalId) async {
    contributionLoads++;
    if (contributionErrors.contains(goalId)) throw StateError('unavailable');
    return contributions[goalId] ?? [];
  }
}

void main() {
  final now = DateTime(2026, 11, 15, 12);

  test(
    'historical summaries isolate the requested month across years',
    () async {
      final source = FakeDataSource()
        ..transactions = [
          transaction('dec', DateTime(2025, 12, 31, 23, 59), 1200),
          transaction('jan', DateTime(2026, 1, 1), 500),
        ]
        ..budgets = [
          CategoryBudget(
            id: 'dec',
            category: 'Food',
            limit: 1000,
            month: 12,
            year: 2025,
          ),
          CategoryBudget(
            id: 'jan',
            category: 'Food',
            limit: 2000,
            month: 1,
            year: 2026,
          ),
        ];
      final service = FinancialSummaryService(dataSource: source);
      final result = await service.build(
        sections: {
          FinancialSummarySection.cashFlow,
          FinancialSummarySection.expensesByCategory,
          FinancialSummarySection.budgets,
        },
        referenceDate: DateTime(2025, 12, 15),
      );
      expect(result.period, '2025-12');
      expect(result.cashFlow!.expenses, 1200);
      expect(result.expensesByCategory!.items.single.amount, 1200);
      expect(result.budgets!.items.single.remaining, -200);
    },
  );

  test('calculates monthly income, expenses, and positive surplus', () async {
    final source = FakeDataSource()
      ..transactions = [
        transaction(
          'in-1',
          DateTime(2026, 11, 1),
          100000,
          type: TransactionType.income,
        ),
        transaction('out-1', DateTime(2026, 11, 4), 25000),
      ];
    final result = await FinancialSummaryService(
      dataSource: source,
    ).build(sections: {FinancialSummarySection.cashFlow}, referenceDate: now);
    expect(result.cashFlow!.income, 100000);
    expect(result.cashFlow!.expenses, 25000);
    expect(result.cashFlow!.surplus, 75000);
  });

  test('preserves a negative monthly surplus as a deficit', () async {
    final source = FakeDataSource()
      ..transactions = [
        transaction(
          'in',
          DateTime(2026, 11, 1),
          10000,
          type: TransactionType.income,
        ),
        transaction('out', DateTime(2026, 11, 4), 12500),
      ];
    final result = await FinancialSummaryService(
      dataSource: source,
    ).build(sections: {FinancialSummarySection.cashFlow}, referenceDate: now);
    expect(result.cashFlow!.surplus, -2500);
  });

  test('groups expenses by normalized category and excludes income', () async {
    final source = FakeDataSource()
      ..transactions = [
        transaction('1', DateTime(2026, 11, 1), 1200, category: 'Food'),
        transaction('2', DateTime(2026, 11, 2), 800, category: 'Food'),
        transaction('3', DateTime(2026, 11, 3), 300, category: 'Travel'),
        transaction(
          '4',
          DateTime(2026, 11, 4),
          5000,
          type: TransactionType.income,
        ),
      ];
    final result = await FinancialSummaryService(dataSource: source).build(
      sections: {FinancialSummarySection.expensesByCategory},
      referenceDate: now,
    );
    expect(result.expensesByCategory!.items.map((item) => item.category), [
      'Food',
      'Travel',
    ]);
    expect(result.expensesByCategory!.items.map((item) => item.amount), [
      2000,
      300,
    ]);
  });

  test(
    'reuses budget calculator for limit, spent, remaining, and status',
    () async {
      final source = FakeDataSource()
        ..transactions = [transaction('1', DateTime(2026, 11, 4), 12000)]
        ..budgets = [budget()];
      final result = await FinancialSummaryService(
        dataSource: source,
      ).build(sections: {FinancialSummarySection.budgets}, referenceDate: now);
      final item = result.budgets!.items.single;
      expect(item.limit, 20000);
      expect(item.spent, 12000);
      expect(item.remaining, 8000);
      expect(item.status, 'onTrack');
      expect(result.budgets!.toJson()['items'], [
        {
          'category': 'Food',
          'limit': 20000.0,
          'spent': 12000.0,
          'remaining_budget': 8000.0,
          'status': 'onTrack',
        },
      ]);
    },
  );

  test(
    'goal progress includes contributions and omits identifiers and name',
    () async {
      final source = FakeDataSource()
        ..goals = [goal()]
        ..contributions['private-goal-id'] = [
          contribution(10000),
          contribution(5000),
        ];
      final result = await FinancialSummaryService(dataSource: source).build(
        sections: {FinancialSummarySection.savingsGoals},
        referenceDate: now,
      );
      final item = result.savingsGoals!.items.single;
      expect(item.target, 50000);
      expect(item.saved, 20000);
      expect(item.remaining, 30000);
      expect(item.progress, 0.4);
      expect(item.goalStatus, 'active');
      expect(jsonEncode(result.toJson()), isNot(contains('private-goal-id')));
      expect(jsonEncode(result.toJson()), isNot(contains('Private goal name')));
    },
  );

  test(
    'no current-month transactions are explicit and report recorded zero',
    () async {
      final source = FakeDataSource()
        ..transactions = [transaction('old', DateTime(2026, 10, 31), 9900)];
      final result = await FinancialSummaryService(
        dataSource: source,
      ).build(sections: {FinancialSummarySection.cashFlow}, referenceDate: now);
      expect(result.cashFlow!.state, SummaryDataState.noRecords);
      expect(result.cashFlow!.income, 0);
      expect(result.cashFlow!.expenses, 0);
      expect(result.cashFlow!.surplus, 0);
    },
  );

  test(
    'missing budgets and goals are distinguished from loading failures',
    () async {
      final source = FakeDataSource();
      final result = await FinancialSummaryService(dataSource: source).build(
        sections: {
          FinancialSummarySection.budgets,
          FinancialSummarySection.savingsGoals,
        },
        referenceDate: now,
      );
      expect(result.budgets!.state, SummaryDataState.noRecords);
      expect(result.savingsGoals!.state, SummaryDataState.noRecords);
      expect(result.budgets!.items, isEmpty);
      expect(result.savingsGoals!.items, isEmpty);
    },
  );

  test(
    'budget loading failures are unavailable and do not report zero limits',
    () async {
      final source = FakeDataSource()
        ..budgetError = StateError('Firestore unavailable');
      final result = await FinancialSummaryService(
        dataSource: source,
      ).build(sections: {FinancialSummarySection.budgets}, referenceDate: now);
      expect(result.budgets!.state, SummaryDataState.unavailable);
      expect(result.budgets!.items, isEmpty);
    },
  );

  test(
    'Firestore loading failures are unavailable, not zero summaries',
    () async {
      final source = FakeDataSource()
        ..transactionError = StateError('Firestore unavailable')
        ..goalError = StateError('Firestore unavailable');
      final result = await FinancialSummaryService(dataSource: source).build(
        sections: {
          FinancialSummarySection.cashFlow,
          FinancialSummarySection.expensesByCategory,
          FinancialSummarySection.budgets,
          FinancialSummarySection.savingsGoals,
        },
        referenceDate: now,
      );
      expect(result.cashFlow!.state, SummaryDataState.unavailable);
      expect(result.cashFlow!.income, isNull);
      expect(result.expensesByCategory!.state, SummaryDataState.unavailable);
      expect(result.budgets!.state, SummaryDataState.unavailable);
      expect(result.savingsGoals!.state, SummaryDataState.unavailable);
    },
  );

  test(
    'invalid transactions are ignored and invalid goals are unavailable',
    () async {
      final source = FakeDataSource()
        ..transactions = [
          transaction('bad-type', DateTime(2026, 11, 1), 800, type: 'other'),
          transaction('negative', DateTime(2026, 11, 2), -50),
          transaction('nan', DateTime(2026, 11, 3), double.nan),
          transaction('valid', DateTime(2026, 11, 4), 300),
        ]
        ..budgets = [budget()]
        ..goals = [goal(target: 0)];
      final result = await FinancialSummaryService(dataSource: source).build(
        sections: {
          FinancialSummarySection.cashFlow,
          FinancialSummarySection.expensesByCategory,
          FinancialSummarySection.budgets,
          FinancialSummarySection.savingsGoals,
        },
        referenceDate: now,
      );
      expect(result.cashFlow!.expenses, 300);
      expect(result.expensesByCategory!.items.single.amount, 300);
      expect(result.budgets!.items.single.spent, 300);
      expect(result.savingsGoals!.state, SummaryDataState.partial);
      expect(
        result.savingsGoals!.items.single.state,
        SummaryDataState.unavailable,
      );
      expect(result.savingsGoals!.items.single.saved, isNull);
    },
  );

  test(
    'JSON includes only requested numeric aggregates and no sensitive source fields',
    () async {
      final source = FakeDataSource()
        ..transactions = [
          transaction(
            'private-transaction-id',
            DateTime(2026, 11, 4),
            300,
            description: 'sensitive description',
            merchant: 'sensitive merchant',
            rawText: 'sensitive SMS body',
          ),
        ];
      final result = await FinancialSummaryService(dataSource: source).build(
        sections: {FinancialSummarySection.expensesByCategory},
        referenceDate: now,
      );
      final json = jsonEncode(result.toJson());
      expect(result.toJson()['currency'], 'PKR');
      expect(
        result.toJson().keys,
        containsAll(['period', 'expenses_by_category']),
      );
      expect(result.toJson().keys, isNot(contains('cash_flow')));
      expect(result.toJson().keys, isNot(contains('budgets')));
      expect(result.toJson().keys, isNot(contains('savings_goals')));
      for (final privateValue in [
        'private-transaction-id',
        'sensitive description',
        'sensitive merchant',
        'sensitive SMS body',
        'uid',
        'token',
      ]) {
        expect(json, isNot(contains(privateValue)));
      }
      expect(formatFinancialSummaryAmount(2500), 'PKR 2,500');
    },
  );

  test(
    'only loads the requested section and its required source data',
    () async {
      final source = FakeDataSource();
      await FinancialSummaryService(dataSource: source).build(
        sections: {FinancialSummarySection.expensesByCategory},
        referenceDate: now,
      );
      expect(source.transactionLoads, 1);
      expect(source.budgetLoads, 0);
      expect(source.goalLoads, 0);
      expect(source.contributionLoads, 0);
    },
  );

  test(
    'uses the existing monthly boundaries for November including month end only',
    () async {
      final source = FakeDataSource()
        ..transactions = [
          transaction(
            'start',
            DateTime(2026, 11, 1),
            100,
            type: TransactionType.income,
          ),
          transaction('end', DateTime(2026, 11, 30, 23, 59), 250),
          transaction('before', DateTime(2026, 10, 31, 23, 59), 5000),
          transaction('next', DateTime(2026, 12, 1), 7000),
        ];
      final result = await FinancialSummaryService(dataSource: source).build(
        sections: {
          FinancialSummarySection.cashFlow,
          FinancialSummarySection.expensesByCategory,
        },
        referenceDate: now,
      );
      expect(result.period, '2026-11');
      expect(result.cashFlow!.income, 100);
      expect(result.cashFlow!.expenses, 250);
      expect(result.expensesByCategory!.items.single.amount, 250);
    },
  );

  test(
    'failed contribution reads mark the goal partial and avoid assumed zero',
    () async {
      final source = FakeDataSource()
        ..goals = [goal(id: 'broken')]
        ..contributionErrors.add('broken');
      final result = await FinancialSummaryService(dataSource: source).build(
        sections: {FinancialSummarySection.savingsGoals},
        referenceDate: now,
      );
      expect(result.savingsGoals!.state, SummaryDataState.partial);
      expect(result.savingsGoals!.items.single.saved, isNull);
      expect(
        result.savingsGoals!.items.single.state,
        SummaryDataState.unavailable,
      );
    },
  );
}
