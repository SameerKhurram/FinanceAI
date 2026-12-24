import '../models/category_budget.dart';
import '../models/finance_transaction.dart';
import '../models/financial_goal.dart';
import '../models/goal_contribution.dart';
import '../models/expense_category.dart';
import '../utils/budget_calculator.dart';
import '../utils/investment_financial_summary.dart';
import '../utils/money_format.dart';
import 'budget_service.dart';
import 'goal_contribution_service.dart';
import 'goal_service.dart';
import 'transaction_service.dart';

enum FinancialSummarySection {
  cashFlow,
  expensesByCategory,
  budgets,
  savingsGoals,
}

enum SummaryDataState { available, noRecords, partial, unavailable }

/// Read-only input boundary. The Firebase implementation below uses services
/// that derive the current user's UID from FirebaseAuth; callers cannot pass a UID.
abstract interface class FinancialSummaryDataSource {
  Future<List<FinanceTransaction>> loadTransactions();
  Future<List<CategoryBudget>> loadBudgets();
  Future<List<FinancialGoal>> loadGoals();
  Future<List<GoalContribution>> loadContributions(String goalId);
}

abstract interface class PeriodFinancialSummaryDataSource {
  Future<List<FinanceTransaction>> loadTransactionsForPeriod(
    DateTime start,
    DateTime end,
  );
  Future<List<CategoryBudget>> loadBudgetsForYear(int year);
}

class FirebaseFinancialSummaryDataSource
    implements FinancialSummaryDataSource, PeriodFinancialSummaryDataSource {
  FirebaseFinancialSummaryDataSource({
    TransactionService? transactions,
    BudgetService? budgets,
    GoalService? goals,
    GoalContributionService? contributions,
  }) : _transactions = transactions ?? TransactionService(),
       _budgets = budgets ?? BudgetService(),
       _goals = goals ?? GoalService(),
       _contributions = contributions ?? GoalContributionService();

  final TransactionService _transactions;
  final BudgetService _budgets;
  final GoalService _goals;
  final GoalContributionService _contributions;

  @override
  Future<List<FinanceTransaction>> loadTransactions() =>
      _transactions.getValidTransactionsForSavingPlan();

  @override
  Future<List<FinanceTransaction>> loadTransactionsForPeriod(
    DateTime start,
    DateTime end,
  ) => _transactions.getValidTransactionsForPeriod(start, end);

  @override
  Future<List<CategoryBudget>> loadBudgetsForYear(int year) =>
      _budgets.getBudgetsForYear(year);

  @override
  Future<List<CategoryBudget>> loadBudgets() => _budgets.watchBudgets().first;

  @override
  Future<List<FinancialGoal>> loadGoals() => _goals.watchGoals().first;

  @override
  Future<List<GoalContribution>> loadContributions(String goalId) =>
      _contributions.watchContributions(goalId).first;
}

class FinancialSummaryService {
  FinancialSummaryService({FinancialSummaryDataSource? dataSource})
    : _dataSource = dataSource ?? FirebaseFinancialSummaryDataSource();

  final FinancialSummaryDataSource _dataSource;

  Future<FinancialSummary> build({
    required Set<FinancialSummarySection> sections,
    DateTime? referenceDate,
  }) async {
    final now = referenceDate ?? DateTime.now();
    final period =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}';
    final needsTransactions =
        sections.contains(FinancialSummarySection.cashFlow) ||
        sections.contains(FinancialSummarySection.expensesByCategory) ||
        sections.contains(FinancialSummarySection.budgets);
    final monthStart = DateTime(now.year, now.month);
    final nextMonthStart = DateTime(now.year, now.month + 1);
    final transactionLoad = needsTransactions
        ? await _load(
            () => _dataSource is PeriodFinancialSummaryDataSource
                ? (_dataSource as PeriodFinancialSummaryDataSource)
                      .loadTransactionsForPeriod(monthStart, nextMonthStart)
                : _dataSource.loadTransactions(),
          )
        : null;
    final transactions = transactionLoad?.available == true
        ? transactionLoad!.value!
              .where(_isValidTransaction)
              .toList(growable: false)
        : const <FinanceTransaction>[];

    CashFlowSummary? cashFlow;
    if (sections.contains(FinancialSummarySection.cashFlow)) {
      cashFlow = transactionLoad!.available
          ? _cashFlow(transactions, now)
          : const CashFlowSummary.unavailable();
    }

    CategoryExpenseSummary? categoryExpenses;
    if (sections.contains(FinancialSummarySection.expensesByCategory)) {
      categoryExpenses = transactionLoad!.available
          ? _categoryExpenses(transactions, now)
          : const CategoryExpenseSummary.unavailable();
    }

    BudgetSummary? budgets;
    if (sections.contains(FinancialSummarySection.budgets)) {
      if (!transactionLoad!.available) {
        budgets = const BudgetSummary.unavailable();
      } else {
        final budgetLoad = await _load(
          () => _dataSource is PeriodFinancialSummaryDataSource
              ? (_dataSource as PeriodFinancialSummaryDataSource)
                    .loadBudgetsForYear(now.year)
              : _dataSource.loadBudgets(),
        );
        budgets = budgetLoad.available
            ? _budgets(budgetLoad.value!, transactions, now)
            : const BudgetSummary.unavailable();
      }
    }

    SavingsGoalSummary? savingsGoals;
    if (sections.contains(FinancialSummarySection.savingsGoals)) {
      savingsGoals = await _savingsGoals(now);
    }

    return FinancialSummary(
      period: period,
      cashFlow: cashFlow,
      expensesByCategory: categoryExpenses,
      budgets: budgets,
      savingsGoals: savingsGoals,
    );
  }

  CashFlowSummary _cashFlow(
    List<FinanceTransaction> transactions,
    DateTime now,
  ) {
    final totals = InvestmentFinancialSummary.fromTransactions(
      transactions,
      referenceDate: now,
    );
    if (!totals.income.isFinite ||
        !totals.expenses.isFinite ||
        !totals.surplus.isFinite) {
      return const CashFlowSummary.unavailable();
    }
    final state = totals.transactionCount == 0
        ? SummaryDataState.noRecords
        : SummaryDataState.available;
    return CashFlowSummary(
      state: state,
      income: totals.income,
      expenses: totals.expenses,
      surplus: totals.surplus,
    );
  }

  CategoryExpenseSummary _categoryExpenses(
    List<FinanceTransaction> transactions,
    DateTime now,
  ) {
    final totals = <String, double>{};
    for (final transaction in transactions) {
      if (!transaction.isExpense ||
          transaction.date.year != now.year ||
          transaction.date.month != now.month ||
          !transaction.amount.isFinite ||
          transaction.amount <= 0) {
        continue;
      }
      final category = ExpenseCategories.normalize(transaction.category);
      totals[category] = (totals[category] ?? 0) + transaction.amount;
    }
    final items =
        totals.entries
            .map(
              (entry) =>
                  CategoryExpense(category: entry.key, amount: entry.value),
            )
            .toList()
          ..sort((a, b) {
            final byAmount = b.amount.compareTo(a.amount);
            return byAmount != 0 ? byAmount : a.category.compareTo(b.category);
          });
    if (items.any((item) => !item.amount.isFinite)) {
      return const CategoryExpenseSummary.unavailable();
    }
    return CategoryExpenseSummary(
      state: items.isEmpty
          ? SummaryDataState.noRecords
          : SummaryDataState.available,
      items: List.unmodifiable(items),
    );
  }

  BudgetSummary _budgets(
    List<CategoryBudget> sourceBudgets,
    List<FinanceTransaction> transactions,
    DateTime now,
  ) {
    final monthBudgets = sourceBudgets
        .where((budget) => budget.year == now.year && budget.month == now.month)
        .toList(growable: false);
    if (monthBudgets.isEmpty) {
      return const BudgetSummary(state: SummaryDataState.noRecords);
    }
    final summary = BudgetCalculator.summarize(
      budgets: monthBudgets,
      transactions: transactions,
      month: now.month,
      year: now.year,
    );
    if (summary.progress.any(
      (progress) =>
          !progress.budget.limit.isFinite ||
          !progress.spent.isFinite ||
          !progress.remaining.isFinite,
    )) {
      return const BudgetSummary.unavailable();
    }
    return BudgetSummary(
      state: SummaryDataState.available,
      items: List.unmodifiable(
        summary.progress.map(
          (progress) => BudgetSummaryItem(
            category: progress.budget.category,
            limit: progress.budget.limit,
            spent: progress.spent,
            remaining: progress.remaining,
            status: progress.status.name,
          ),
        ),
      ),
    );
  }

  Future<SavingsGoalSummary> _savingsGoals(DateTime now) async {
    final goalsLoad = await _load(_dataSource.loadGoals);
    if (!goalsLoad.available) return const SavingsGoalSummary.unavailable();
    final goals = goalsLoad.value!;
    if (goals.isEmpty) {
      return const SavingsGoalSummary(state: SummaryDataState.noRecords);
    }

    final items = await Future.wait(
      goals.map((goal) async {
        if (!_validGoal(goal)) {
          return GoalProgressSummary.unavailable(goal.targetAmount);
        }
        try {
          final contributions = await _dataSource.loadContributions(goal.id);
          if (contributions.any(
            (contribution) =>
                !contribution.amount.isFinite || contribution.amount <= 0,
          )) {
            return GoalProgressSummary.unavailable(goal.targetAmount);
          }
          final contributed = contributions.fold<double>(
            0,
            (sum, contribution) => sum + contribution.amount,
          );
          if (!contributed.isFinite) {
            return GoalProgressSummary.unavailable(goal.targetAmount);
          }
          final withContributions = goal.withContributionTotal(contributed);
          if (!withContributions.currentSaved.isFinite ||
              !withContributions.progress.isFinite) {
            return GoalProgressSummary.unavailable(goal.targetAmount);
          }
          return GoalProgressSummary(
            state: SummaryDataState.available,
            target: withContributions.targetAmount,
            saved: withContributions.currentSaved,
            remaining: withContributions.remainingAmount,
            progress: withContributions.displayedProgress,
            goalStatus: withContributions.statusAt(now).name,
          );
        } catch (_) {
          return GoalProgressSummary.unavailable(goal.targetAmount);
        }
      }),
    );
    final hasUnavailable = items.any(
      (item) => item.state == SummaryDataState.unavailable,
    );
    return SavingsGoalSummary(
      state: hasUnavailable
          ? SummaryDataState.partial
          : SummaryDataState.available,
      items: List.unmodifiable(items),
    );
  }

  bool _validGoal(FinancialGoal goal) =>
      goal.targetAmount.isFinite &&
      goal.targetAmount > 0 &&
      goal.initialSavedAmount.isFinite &&
      goal.initialSavedAmount >= 0;

  bool _isValidTransaction(FinanceTransaction transaction) =>
      TransactionType.isValid(transaction.type) &&
      transaction.amount.isFinite &&
      transaction.amount > 0 &&
      transaction.date.year >= 1;

  Future<_LoadResult<T>> _load<T>(Future<T> Function() load) async {
    try {
      return _LoadResult<T>.success(await load());
    } catch (_) {
      return _LoadResult<T>.failure();
    }
  }
}

class _LoadResult<T> {
  const _LoadResult._({required this.available, this.value});
  const _LoadResult.success(T value) : this._(available: true, value: value);
  const _LoadResult.failure() : this._(available: false);

  final bool available;
  final T? value;
}

class FinancialSummary {
  const FinancialSummary({
    required this.period,
    this.cashFlow,
    this.expensesByCategory,
    this.budgets,
    this.savingsGoals,
  });

  final String period;
  final CashFlowSummary? cashFlow;
  final CategoryExpenseSummary? expensesByCategory;
  final BudgetSummary? budgets;
  final SavingsGoalSummary? savingsGoals;

  Map<String, Object?> toJson() => {
    'currency': 'PKR',
    'period': period,
    if (cashFlow != null) 'cash_flow': cashFlow!.toJson(),
    if (expensesByCategory != null)
      'expenses_by_category': expensesByCategory!.toJson(),
    if (budgets != null) 'budgets': budgets!.toJson(),
    if (savingsGoals != null) 'savings_goals': savingsGoals!.toJson(),
  };
}

class CashFlowSummary {
  const CashFlowSummary({
    required this.state,
    required this.income,
    required this.expenses,
    required this.surplus,
  });
  const CashFlowSummary.unavailable()
    : state = SummaryDataState.unavailable,
      income = null,
      expenses = null,
      surplus = null;

  final SummaryDataState state;
  final double? income;
  final double? expenses;
  final double? surplus;

  Map<String, Object?> toJson() => {
    'state': state.name,
    'income': income,
    'expenses': expenses,
    'surplus': surplus,
  };
}

class CategoryExpense {
  const CategoryExpense({required this.category, required this.amount});
  final String category;
  final double amount;

  Map<String, Object> toJson() => {'category': category, 'amount': amount};
}

class CategoryExpenseSummary {
  const CategoryExpenseSummary({required this.state, this.items = const []});
  const CategoryExpenseSummary.unavailable()
    : state = SummaryDataState.unavailable,
      items = const [];

  final SummaryDataState state;
  final List<CategoryExpense> items;

  Map<String, Object?> toJson() => {
    'state': state.name,
    'items': items.map((item) => item.toJson()).toList(growable: false),
  };
}

class BudgetSummary {
  const BudgetSummary({required this.state, this.items = const []});
  const BudgetSummary.unavailable()
    : state = SummaryDataState.unavailable,
      items = const [];

  final SummaryDataState state;
  final List<BudgetSummaryItem> items;

  Map<String, Object?> toJson() => {
    'state': state.name,
    'items': items.map((item) => item.toJson()).toList(growable: false),
  };
}

class BudgetSummaryItem {
  const BudgetSummaryItem({
    required this.category,
    required this.limit,
    required this.spent,
    required this.remaining,
    required this.status,
  });
  final String category;
  final double limit;
  final double spent;

  /// A budget-limit balance only; it is not the user's available cash.
  final double remaining;
  final String status;

  Map<String, Object> toJson() => {
    'category': category,
    'limit': limit,
    'spent': spent,
    'remaining_budget': remaining,
    'status': status,
  };
}

class SavingsGoalSummary {
  const SavingsGoalSummary({required this.state, this.items = const []});
  const SavingsGoalSummary.unavailable()
    : state = SummaryDataState.unavailable,
      items = const [];

  final SummaryDataState state;
  final List<GoalProgressSummary> items;

  Map<String, Object?> toJson() => {
    'state': state.name,
    'items': items.map((item) => item.toJson()).toList(growable: false),
  };
}

class GoalProgressSummary {
  const GoalProgressSummary({
    required this.state,
    required this.target,
    required this.saved,
    required this.remaining,
    required this.progress,
    required this.goalStatus,
  });
  GoalProgressSummary.unavailable(double target)
    : state = SummaryDataState.unavailable,
      target = target.isFinite && target > 0 ? target : null,
      saved = null,
      remaining = null,
      progress = null,
      goalStatus = null;

  final SummaryDataState state;
  final double? target;
  final double? saved;
  final double? remaining;

  /// A fraction from 0 to 1, clamped like FinancialGoal.displayedProgress.
  final double? progress;
  final String? goalStatus;

  Map<String, Object?> toJson() => {
    'state': state.name,
    'target': target,
    'saved': saved,
    'remaining': remaining,
    'progress': progress,
    'goal_status': goalStatus,
  };
}

/// Formats an aggregate for Flutter presentation. JSON amounts remain numeric.
String formatFinancialSummaryAmount(double amount) => formatPkr(amount);
