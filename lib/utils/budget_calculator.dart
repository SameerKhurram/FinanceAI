import '../models/category_budget.dart';
import '../models/expense_category.dart';
import '../models/finance_transaction.dart';

enum BudgetStatus {
  onTrack('On Track'),
  nearLimit('Near Limit'),
  limitReached('Limit Reached'),
  exceeded('Exceeded');

  const BudgetStatus(this.label);
  final String label;
}

class BudgetProgress {
  const BudgetProgress({required this.budget, required this.spent});
  final CategoryBudget budget;
  final double spent;

  double get remaining => budget.limit - spent;
  double get percentageUsed => spent / budget.limit * 100;
  double get exceededAmount => spent > budget.limit ? spent - budget.limit : 0;
  BudgetStatus get status => BudgetCalculator.status(spent, budget.limit);
}

class MonthlyBudgetSummary {
  const MonthlyBudgetSummary({
    required this.progress,
    required this.totalMonthlySpending,
    required this.unbudgetedSpending,
    required this.uncategorizedSpending,
  });

  final List<BudgetProgress> progress;
  final double totalMonthlySpending;
  final double unbudgetedSpending;
  final double uncategorizedSpending;

  double get totalBudget =>
      progress.fold(0, (sum, item) => sum + item.budget.limit);
  double get budgetedSpending =>
      progress.fold(0, (sum, item) => sum + item.spent);
  double get budgetRemaining => totalBudget - budgetedSpending;
  double get percentageUsed =>
      totalBudget > 0 ? budgetedSpending / totalBudget * 100 : 0;
  int get activeBudgetCount => progress.length;
  int count(BudgetStatus status) =>
      progress.where((item) => item.status == status).length;
}

class BudgetCalculator {
  static const moneyEpsilon = 0.01;

  static BudgetStatus status(double spent, double limit) {
    final difference = spent - limit;
    if (difference >= moneyEpsilon) return BudgetStatus.exceeded;
    if (difference.abs() < moneyEpsilon) return BudgetStatus.limitReached;
    if (spent / limit >= 0.8) return BudgetStatus.nearLimit;
    return BudgetStatus.onTrack;
  }

  static DateTime shiftMonth(DateTime selected, int offset) =>
      DateTime(selected.year, selected.month + offset);

  static MonthlyBudgetSummary summarize({
    required Iterable<CategoryBudget> budgets,
    required Iterable<FinanceTransaction> transactions,
    required int month,
    required int year,
  }) {
    final selectedBudgets = budgets
        .where((budget) => budget.month == month && budget.year == year)
        .toList(growable: false);
    final budgetCategories = selectedBudgets
        .map((budget) => budget.category)
        .toSet();
    final totals = <String, double>{};
    var total = 0.0;
    var uncategorized = 0.0;
    var unbudgeted = 0.0;
    for (final transaction in transactions) {
      if (transaction.type != TransactionType.expense ||
          transaction.date.month != month ||
          transaction.date.year != year) {
        continue;
      }
      total += transaction.amount;
      final category = ExpenseCategories.normalize(transaction.category);
      if (category == ExpenseCategories.uncategorized) {
        uncategorized += transaction.amount;
      } else if (!budgetCategories.contains(category)) {
        unbudgeted += transaction.amount;
      }
      totals[category] = (totals[category] ?? 0) + transaction.amount;
    }
    return MonthlyBudgetSummary(
      progress: List.unmodifiable(
        selectedBudgets.map(
          (budget) => BudgetProgress(
            budget: budget,
            spent: budget.category == ExpenseCategories.uncategorized
                ? 0
                : totals[budget.category] ?? 0,
          ),
        ),
      ),
      totalMonthlySpending: total,
      unbudgetedSpending: unbudgeted,
      uncategorizedSpending: uncategorized,
    );
  }
}
