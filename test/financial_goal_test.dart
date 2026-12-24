import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/financial_goal.dart';

void main() {
  final today = DateTime(2026, 11, 7);
  FinancialGoal goal({double target = 100, double saved = 40, DateTime? due}) =>
      FinancialGoal(
        id: 'g',
        name: 'Trip',
        targetAmount: target,
        initialSavedAmount: saved,
        targetDate: due ?? DateTime(2026, 12, 1),
      );

  test(
    'Firestore maps preserve source fields and parse timestamps; category is optional',
    () {
      final created = DateTime(2026, 1, 1),
          updated = DateTime(2026, 2, 1),
          due = DateTime(2027, 1, 5);
      final parsed = FinancialGoal.fromMap('goal-id', {
        'name': 'Trip',
        'targetAmount': 500,
        'initialSavedAmount': 20,
        'targetDate': Timestamp.fromDate(due),
        'createdAt': Timestamp.fromDate(created),
        'updatedAt': Timestamp.fromDate(updated),
      });
      expect(parsed.id, 'goal-id');
      expect(parsed.category, isNull);
      expect(parsed.targetDate, due);
      expect(parsed.createdAt, created);
      expect(parsed.updatedAt, updated);
      expect(
        parsed.toCreateMap().keys,
        unorderedEquals([
          'name',
          'targetAmount',
          'initialSavedAmount',
          'targetDate',
          'createdAt',
          'updatedAt',
        ]),
      );
      expect(
        parsed.toUpdateMap().keys,
        unorderedEquals([
          'name',
          'category',
          'targetAmount',
          'initialSavedAmount',
          'targetDate',
          'updatedAt',
        ]),
      );
      expect(parsed.toUpdateMap(), isNot(contains('createdAt')));
      expect(parsed.toCreateMap().keys, isNot(contains('progress')));
    },
  );
  test('derives active status, remaining amount and progress', () {
    final g = goal();
    expect(g.statusAt(today), GoalStatus.active);
    expect(g.remainingAmount, 60);
    expect(g.progress, .4);
    expect(g.displayedProgress, .4);
  });
  test(
    'completed takes precedence and progress bar caps while saved value remains uncapped',
    () {
      final g = goal(target: 100, saved: 125, due: DateTime(2026, 1, 1));
      expect(g.statusAt(today), GoalStatus.completed);
      expect(g.currentSaved, 125);
      expect(g.remainingAmount, 0);
      expect(g.progress, 1.25);
      expect(g.displayedProgress, 1);
    },
  );
  test('overdue comparison is by calendar date, not time of day', () {
    expect(
      goal(due: DateTime(2026, 11, 6, 23, 59)).statusAt(today),
      GoalStatus.overdue,
    );
    expect(
      goal(due: DateTime(2026, 11, 7)).statusAt(DateTime(2026, 11, 7, 23, 59)),
      GoalStatus.active,
    );
  });
}
