import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/models/goal_contribution.dart';
import 'package:ai_finance_app/utils/contribution_validator.dart';

void main() {
  test('contribution stores amount, date and server timestamp only', () {
    final day = DateTime(2026, 11, 7);
    final item = GoalContribution.fromMap('c1', {
      'amount': 500,
      'contributedAt': Timestamp.fromDate(day),
      'createdAt': Timestamp.fromDate(day),
    });
    expect(item.id, 'c1');
    expect(item.amount, 500);
    expect(item.contributedAt, day);
    expect(
      item.toCreateMap().keys,
      unorderedEquals(['amount', 'contributedAt', 'createdAt']),
    );
    expect(
      () =>
          GoalContribution.fromMap('bad', {'amount': -1, 'contributedAt': day}),
      throwsFormatException,
    );
  });
  test(
    'positive contribution and today or past accepted; invalid amounts and future rejected',
    () {
      final today = DateTime(2026, 11, 7);
      expect(ContributionValidator.amount('100'), isNull);
      for (final text in ['0', '-1', 'NaN', 'Infinity', '1e999']) {
        expect(ContributionValidator.amount(text), isNotNull);
      }
      expect(ContributionValidator.date(today, today), isNull);
      expect(ContributionValidator.date(DateTime(2026, 11, 6), today), isNull);
      expect(
        ContributionValidator.date(DateTime(2026, 11, 8), today),
        isNotNull,
      );
    },
  );
  test(
    'goal derives saved, remaining, progress and status from transient total',
    () {
      final base = FinancialGoal(
        id: 'g',
        name: 'Trip',
        targetAmount: 100,
        initialSavedAmount: 20,
        targetDate: DateTime(2026, 11, 6),
      );
      expect(base.currentSaved, 20);
      expect(base.statusAt(DateTime(2026, 11, 7)), GoalStatus.overdue);
      final one = base.withContributionTotal(10);
      expect(one.currentSaved, 30);
      expect(one.remainingAmount, 70);
      expect(one.progress, .3);
      final many = base.withContributionTotal(10 + 80);
      expect(many.currentSaved, 110);
      expect(many.remainingAmount, 0);
      expect(many.progress, 1.1);
      expect(many.displayedProgress, 1);
      expect(many.statusAt(DateTime(2026, 11, 7)), GoalStatus.completed);
      expect(many.toCreateMap().containsKey('contributionTotal'), isFalse);
      expect(many.toUpdateMap().containsKey('currentSaved'), isFalse);
    },
  );
}
