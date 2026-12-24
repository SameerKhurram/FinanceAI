import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/goal_contribution.dart';
import 'package:ai_finance_app/screens/goal_contributions_screen.dart';
import 'package:ai_finance_app/screens/goals_screen.dart';
import 'package:ai_finance_app/services/goal_contribution_service.dart';

class _Firestore extends Fake implements FirebaseFirestore {}

class _Auth extends Fake implements FirebaseAuth {}

class _Service extends GoalContributionService {
  _Service() : super(firestore: _Firestore(), firebaseAuth: _Auth());
  GoalContribution? added;
  String? deleted;
  @override
  Future<String> addContribution(
    String goalId,
    GoalContribution contribution,
  ) async {
    added = contribution;
    return 'new';
  }

  @override
  Future<void> deleteContribution(String goalId, String contributionId) async {
    deleted = contributionId;
  }
}

final goal = FinancialGoal(
  id: 'g',
  name: 'Trip',
  targetAmount: 100,
  initialSavedAmount: 20,
  targetDate: DateTime(2027),
);
final contribution = GoalContribution(
  id: 'c',
  amount: 30,
  contributedAt: DateTime(2026, 11, 6),
);

void main() {
  testWidgets(
    'negative recent amount is explained without a negative available figure',
    (tester) async {
      final records = [
        for (final month in [8, 9]) ...[
          FinanceTransaction(
            id: 'i$month',
            amount: 100,
            description: 'Income',
            category: 'Uncategorized',
            date: DateTime(2026, month, 1),
            type: TransactionType.income,
          ),
          FinanceTransaction(
            id: 'e$month',
            amount: 200,
            description: 'Expense',
            category: 'Uncategorized',
            date: DateTime(2026, month, 2),
            type: TransactionType.expense,
          ),
        ],
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: GoalContributionsScreen(
            goal: goal,
            today: DateTime(2026, 11, 8),
            contributionsStream: Stream.value([]),
            transactionsFuture: Future.value(records),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Plan needs adjustment'), findsOneWidget);
      expect(
        find.textContaining(
          'Spending exceeded recorded income by about PKR 100 per month.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('-PKR'), findsNothing);
    },
  );
  testWidgets('zero recent amount is described as equal income and spending', (
    tester,
  ) async {
    final records = [
      for (final month in [8, 9]) ...[
        FinanceTransaction(
          id: 'i$month',
          amount: 100,
          description: 'Income',
          category: 'Other',
          date: DateTime(2026, month, 1),
          type: TransactionType.income,
        ),
        FinanceTransaction(
          id: 'e$month',
          amount: 100,
          description: 'Expense',
          category: 'Other',
          date: DateTime(2026, month, 2),
          type: TransactionType.expense,
        ),
      ],
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: GoalContributionsScreen(
          goal: goal,
          today: DateTime(2026, 11, 8),
          contributionsStream: Stream.value([]),
          transactionsFuture: Future.value(records),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Your recorded income and spending were about equal.'),
      findsOneWidget,
    );
  });
  testWidgets('monthly recommendation rounds up to next ten only for display', (
    tester,
  ) async {
    final largeGoal = FinancialGoal(
      id: 'big',
      name: 'Big goal',
      targetAmount: 180000,
      initialSavedAmount: 0,
      targetDate: DateTime(2027, 11, 1),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GoalContributionsScreen(
          goal: largeGoal,
          today: DateTime(2026, 11, 8),
          contributionsStream: Stream.value([]),
          transactionsFuture: Future.value([]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PKR 13,850 / month'), findsOneWidget);
    expect(find.textContaining('13,846'), findsNothing);
  });
  testWidgets(
    'saving plan loads independently and shows unavailable capacity',
    (tester) async {
      final pending = Completer<List<FinanceTransaction>>();
      await tester.pumpWidget(
        MaterialApp(
          home: GoalContributionsScreen(
            goal: goal,
            today: DateTime(2026, 11, 8),
            contributionsStream: Stream.value([]),
            transactionsFuture: pending.future,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Loading saving plan…'), findsOneWidget);
      pending.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('Not enough history yet'), findsOneWidget);
      expect(find.textContaining('Save about'), findsOneWidget);
      expect(
        find.textContaining('Record income in at least 2 recent months'),
        findsOneWidget,
      );
      expect(find.textContaining('Based on Aug–Oct 2026'), findsOneWidget);
    },
  );
  testWidgets('saving plan uses recorded income and contributions', (
    tester,
  ) async {
    final transactions = [
      for (final month in [8, 9])
        FinanceTransaction(
          id: '$month',
          amount: 100,
          description: 'Income',
          category: 'Salary',
          date: DateTime(2026, month, 1),
          type: TransactionType.income,
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: GoalContributionsScreen(
          goal: goal,
          today: DateTime(2026, 11, 8),
          contributionsStream: Stream.value([contribution]),
          transactionsFuture: Future.value(transactions),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('You’re on track'), findsOneWidget);
    expect(find.textContaining('Save about'), findsOneWidget);
    expect(
      find.textContaining(
        'You usually had about PKR 100 per month left after recorded expenses.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Based on Aug–Oct 2026'), findsOneWidget);
  });
  testWidgets('transaction failure leaves contribution history available', (
    tester,
  ) async {
    final pending = Completer<List<FinanceTransaction>>();
    await tester.pumpWidget(
      MaterialApp(
        home: GoalContributionsScreen(
          goal: goal,
          contributionsStream: Stream.value([contribution]),
          transactionsFuture: pending.future,
        ),
      ),
    );
    await tester.pump();
    pending.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.text('PKR 30'), findsOneWidget);
    expect(
      find.textContaining('Unable to load transaction history'),
      findsOneWidget,
    );
  });
  testWidgets('history has empty and populated states', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GoalContributionsScreen(
          goal: goal,
          contributionsStream: Stream.value([]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('No contributions yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: GoalContributionsScreen(
          goal: goal,
          contributionsStream: Stream.value([contribution]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PKR 30'), findsOneWidget);
    expect(find.text('Saved: PKR 50'), findsOneWidget);
  });
  testWidgets('add contribution uses amount and chosen date', (tester) async {
    final service = _Service();
    await tester.pumpWidget(
      MaterialApp(
        home: GoalContributionsScreen(
          goal: goal,
          service: service,
          today: DateTime(2026, 11, 7),
          contributionsStream: Stream.value([]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Contribution'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '15');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(service.added?.amount, 15);
    expect(service.added?.contributedAt, DateTime(2026, 11, 7));
  });
  testWidgets('delete contribution requires confirmation', (tester) async {
    final service = _Service();
    await tester.pumpWidget(
      MaterialApp(
        home: GoalContributionsScreen(
          goal: goal,
          service: service,
          contributionsStream: Stream.value([contribution]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byTooltip('Delete contribution'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete contribution'));
    await tester.pumpAndSettle();
    expect(find.text('Delete contribution?'), findsOneWidget);
    expect(service.deleted, isNull);
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(service.deleted, 'c');
  });
  testWidgets('goal progress reacts to contribution stream changes', (
    tester,
  ) async {
    final stream = StreamController<List<GoalContribution>>();
    stream.add([]);
    await tester.pumpWidget(
      MaterialApp(
        home: GoalsScreen(
          goalsStream: Stream.value([goal]),
          contributionsForGoal: (_) => stream.stream,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.text('20% saved'), findsOneWidget);
    stream.add([contribution]);
    await tester.pump();
    await tester.pump();
    expect(find.text('50% saved'), findsOneWidget);
    stream.add([]);
    await tester.pump();
    await tester.pump();
    expect(find.text('20% saved'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    stream.close();
  });
}
