import '../models/finance_transaction.dart';
import '../models/financial_goal.dart';

enum SavingPlanState {
  completed,
  overdue,
  onTrack,
  needsAdjustment,
  capacityUnavailable,
}

class SavingPlanResult {
  const SavingPlanResult({
    required this.state,
    required this.remainingAmount,
    required this.usableMonths,
    required this.analysisStartMonth,
    required this.analysisEndMonth,
    this.remainingMonths,
    this.requiredMonthlySaving,
    this.estimatedAvailableSavingsPerMonth,
  });
  final SavingPlanState state;
  final double remainingAmount;
  final int usableMonths;
  final DateTime analysisStartMonth;
  final DateTime analysisEndMonth;
  final int? remainingMonths;
  final double? requiredMonthlySaving;
  final double? estimatedAvailableSavingsPerMonth;
}

class GoalSavingPlanCalculator {
  static List<DateTime> completedMonths(DateTime now) =>
      List.generate(3, (i) => DateTime(now.year, now.month - 3 + i));

  static SavingPlanResult calculate({
    required FinancialGoal goal,
    required Iterable<FinanceTransaction> transactions,
    required DateTime now,
  }) {
    final months = completedMonths(now);
    final income = <DateTime, double>{};
    final expenses = <DateTime, double>{};
    for (final transaction in transactions) {
      if (!TransactionType.isValid(transaction.type) ||
          !transaction.amount.isFinite ||
          transaction.amount <= 0) {
        continue;
      }
      final month = DateTime(transaction.date.year, transaction.date.month);
      if (!months.contains(month)) continue;
      final totals = transaction.isIncome ? income : expenses;
      totals[month] = (totals[month] ?? 0) + transaction.amount;
    }
    final usable = months.where(income.containsKey).toList();
    final estimate = usable.length >= 2
        ? usable
                  .map((month) => income[month]! - (expenses[month] ?? 0))
                  .reduce((a, b) => a + b) /
              usable.length
        : null;
    final status = goal.statusAt(now);
    if (status == GoalStatus.completed) {
      return SavingPlanResult(
        state: SavingPlanState.completed,
        remainingAmount: 0,
        usableMonths: usable.length,
        analysisStartMonth: months.first,
        analysisEndMonth: months.last,
        estimatedAvailableSavingsPerMonth: estimate,
      );
    }
    if (status == GoalStatus.overdue) {
      return SavingPlanResult(
        state: SavingPlanState.overdue,
        remainingAmount: goal.remainingAmount,
        usableMonths: usable.length,
        analysisStartMonth: months.first,
        analysisEndMonth: months.last,
        estimatedAvailableSavingsPerMonth: estimate,
      );
    }
    final remainingMonths =
        (goal.targetDate.year - now.year) * 12 +
        goal.targetDate.month -
        now.month +
        1;
    final required = goal.remainingAmount / remainingMonths;
    return SavingPlanResult(
      state: estimate == null
          ? SavingPlanState.capacityUnavailable
          : estimate >= required
          ? SavingPlanState.onTrack
          : SavingPlanState.needsAdjustment,
      remainingAmount: goal.remainingAmount,
      usableMonths: usable.length,
      analysisStartMonth: months.first,
      analysisEndMonth: months.last,
      remainingMonths: remainingMonths,
      requiredMonthlySaving: required,
      estimatedAvailableSavingsPerMonth: estimate,
    );
  }
}
