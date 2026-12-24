import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/utils/goal_saving_plan_calculator.dart';

final now = DateTime(2026, 11, 8);
FinancialGoal goal({
  DateTime? due,
  double saved = 0,
  double contributions = 0,
  double target = 40000,
}) => FinancialGoal(
  id: 'g',
  name: 'Goal',
  targetAmount: target,
  initialSavedAmount: saved,
  contributionTotal: contributions,
  targetDate: due ?? DateTime(2026, 12, 1),
);
FinanceTransaction tx(
  int month,
  double amount,
  String type, {
  int year = 2026,
  String category = 'Uncategorized',
}) => FinanceTransaction(
  id: '$year-$month-$type-$amount',
  amount: amount,
  description: 'record',
  category: category,
  date: DateTime(year, month, 10),
  type: type,
);
SavingPlanResult plan(
  List<FinanceTransaction> transactions, {
  FinancialGoal? g,
  DateTime? date,
}) => GoalSavingPlanCalculator.calculate(
  goal: g ?? goal(),
  transactions: transactions,
  now: date ?? now,
);

void main() {
  test('window uses three completed months and crosses year boundary', () {
    expect(GoalSavingPlanCalculator.completedMonths(now), [
      DateTime(2026, 8),
      DateTime(2026, 9),
      DateTime(2026, 10),
    ]);
    expect(GoalSavingPlanCalculator.completedMonths(DateTime(2027, 1, 5)), [
      DateTime(2026, 10),
      DateTime(2026, 11),
      DateTime(2026, 12),
    ]);
  });
  test(
    'two income months suffice; average excludes expense-only month and current month',
    () {
      final p = plan([
        tx(8, 80000, 'income'),
        tx(8, 50000, 'expense'),
        tx(9, 90000, 'income'),
        tx(9, 60000, 'expense'),
        tx(10, 999999, 'expense'),
        tx(11, 999999, 'income'),
      ]);
      expect(p.usableMonths, 2);
      expect(p.estimatedAvailableSavingsPerMonth, 30000);
      expect(p.state, SavingPlanState.onTrack);
    },
  );
  test(
    'income-only month has zero recorded expenses; empty month is unusable',
    () {
      final p = plan([tx(8, 20000, 'income'), tx(9, 10000, 'income')]);
      expect(p.usableMonths, 2);
      expect(p.estimatedAvailableSavingsPerMonth, 15000);
    },
  );
  test('zero or one income month means unavailable, not zero', () {
    expect(
      plan([tx(8, 1000, 'expense')]).estimatedAvailableSavingsPerMonth,
      isNull,
    );
    final one = plan([tx(8, 5000, 'income'), tx(9, 500, 'expense')]);
    expect(one.usableMonths, 1);
    expect(one.estimatedAvailableSavingsPerMonth, isNull);
    expect(one.state, SavingPlanState.capacityUnavailable);
    expect(one.requiredMonthlySaving, 20000);
  });
  test(
    'three income months average only valid type, date and positive finite amounts',
    () {
      final p = plan([
        tx(8, 10000, 'income'),
        tx(9, 10000, 'income'),
        tx(10, 10000, 'income'),
        tx(8, 5000, 'expense'),
        tx(8, 9999, 'invalid'),
        tx(9, 0, 'expense'),
        tx(9, -100, 'expense'),
        tx(10, double.nan, 'expense'),
        tx(7, 9999, 'expense'),
        tx(11, 9999, 'expense'),
      ]);
      expect(p.usableMonths, 3);
      expect(p.estimatedAvailableSavingsPerMonth, closeTo(25000 / 3, .001));
    },
  );
  test('future and current month requirements use inclusive periods', () {
    expect(plan([], g: goal(due: DateTime(2027, 2, 1))).remainingMonths, 4);
    expect(plan([], g: goal(due: DateTime(2026, 11, 30))).remainingMonths, 1);
    expect(plan([], g: goal(due: now)).requiredMonthlySaving, 40000);
    expect(
      plan(
        [],
        g: goal(due: DateTime(2027, 1, 1)),
        date: DateTime(2026, 12, 10),
      ).remainingMonths,
      2,
    );
  });
  test('direct comparison classifies greater, equal and lower capacity', () {
    final income = [tx(8, 20000, 'income'), tx(9, 20000, 'income')];
    expect(plan(income).state, SavingPlanState.onTrack);
    expect(
      plan([tx(8, 25000, 'income'), tx(9, 25000, 'income')]).state,
      SavingPlanState.onTrack,
    );
    expect(
      plan([tx(8, 15000, 'income'), tx(9, 15000, 'income')]).state,
      SavingPlanState.needsAdjustment,
    );
  });
  test('contributions reduce requirement and can complete overdue goal', () {
    expect(
      plan(
        [],
        g: goal(saved: 10000, contributions: 10000),
      ).requiredMonthlySaving,
      10000,
    );
    final completed = plan(
      [],
      g: goal(due: DateTime(2026, 1), contributions: 40000),
    );
    expect(completed.state, SavingPlanState.completed);
    expect(completed.requiredMonthlySaving, isNull);
    final overdue = plan([], g: goal(due: DateTime(2026, 1)));
    expect(overdue.state, SavingPlanState.overdue);
    expect(overdue.remainingMonths, isNull);
  });
}
