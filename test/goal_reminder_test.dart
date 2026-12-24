import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/utils/goal_reminder.dart';

void main() {
  final today = DateTime(2026, 12, 20, 23, 45);
  FinancialGoal goal(DateTime due, {double saved = 0}) => FinancialGoal(
    id: 'g',
    name: 'Goal',
    targetAmount: 100,
    initialSavedAmount: saved,
    targetDate: due,
  );
  test(
    'more than 30 calendar days has no reminder',
    () => expect(
      GoalReminder.message(goal(DateTime(2027, 1, 20)), today),
      isNull,
    ),
  );
  test('8 to 30 days shows due soon across year boundary', () {
    expect(
      GoalReminder.message(goal(DateTime(2027, 1, 7)), today),
      'Due in 18 days',
    );
    expect(
      GoalReminder.message(goal(DateTime(2027, 1, 19)), today),
      'Due in 30 days',
    );
  });
  test('1 to 7 days uses calendar days', () {
    expect(
      GoalReminder.message(goal(DateTime(2026, 12, 21, 0, 1)), today),
      '1 day left',
    );
    expect(
      GoalReminder.message(goal(DateTime(2026, 12, 27)), today),
      '7 days left',
    );
  });
  test(
    'today ignores time of day',
    () => expect(
      GoalReminder.message(goal(DateTime(2026, 12, 20)), today),
      'Due today',
    ),
  );
  test(
    'overdue has no active reminder',
    () => expect(
      GoalReminder.message(goal(DateTime(2026, 12, 19)), today),
      isNull,
    ),
  );
  test(
    'completed goal has no active reminder',
    () => expect(
      GoalReminder.message(goal(DateTime(2026, 12, 20), saved: 100), today),
      isNull,
    ),
  );
}
