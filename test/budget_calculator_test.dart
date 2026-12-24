import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/models/category_budget.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/utils/budget_calculator.dart';

CategoryBudget budget({
  String category = 'Food',
  double limit = 20000,
  int month = 10,
  int year = 2026,
}) => CategoryBudget(
  id: CategoryBudget.documentId(category: category, month: month, year: year),
  category: category,
  limit: limit,
  month: month,
  year: year,
);

FinanceTransaction expense(
  double amount, {
  String category = 'Food',
  int month = 10,
  int year = 2026,
  String type = TransactionType.expense,
}) => FinanceTransaction(
  id: 'transaction',
  amount: amount,
  description: 'Test transaction',
  category: category,
  date: DateTime(year, month, 15),
  type: type,
);

MonthlyBudgetSummary summary(
  List<FinanceTransaction> transactions, {
  List<CategoryBudget>? budgets,
}) => BudgetCalculator.summarize(
  budgets: budgets ?? [budget()],
  transactions: transactions,
  month: 10,
  year: 2026,
);

void main() {
  test('Other budget matches only Other while legacy categories remain separate', () {
    final result = summary([
      expense(100, category: 'Other'),
      expense(200, category: 'Education'),
      expense(300, category: 'Transfer'),
      expense(400, category: 'Uncategorized'),
      expense(500, category: 'Other', type: TransactionType.income),
    ], budgets: [budget(category: 'Other')]);
    expect(result.progress.single.spent, 100);
    expect(result.unbudgetedSpending, 500);
    expect(result.uncategorizedSpending, 400);
    expect(result.totalMonthlySpending, 1000);
  });

  test('legacy Education and Transfer budgets still match their own historical expenses', () {
    final result = summary([
      expense(200, category: 'Education'),
      expense(300, category: 'Transfer'),
    ], budgets: [budget(category: 'Education'), budget(category: 'Transfer')]);
    expect(result.progress.map((item) => item.spent), [200, 300]);
  });

  test('historical Uncategorized budget remains readable without double counting spending', () {
    final result = summary([
      expense(400, category: 'Uncategorized'),
    ], budgets: [budget(category: 'Uncategorized')]);
    expect(result.progress.single.spent, 0);
    expect(result.uncategorizedSpending, 400);
    expect(result.budgetedSpending, 0);
    expect(result.totalMonthlySpending, 400);
  });
  test('on track sums expenses and calculates remaining and percentage', () {
    final result = summary([
      expense(5000),
      expense(4000),
      expense(3000),
    ]).progress.single;
    expect(result.spent, 12000);
    expect(result.remaining, 8000);
    expect(result.percentageUsed, 60);
    expect(result.exceededAmount, 0);
    expect(result.status, BudgetStatus.onTrack);
  });

  for (final amount in [16000.0, 17000.0]) {
    test('near limit at $amount', () {
      final result = summary([expense(amount)]).progress.single;
      expect(result.status, BudgetStatus.nearLimit);
      expect(result.percentageUsed, amount / 20000 * 100);
    });
  }

  test('just below 80 percent stays on track', () {
    final result = summary([expense(15999)]).progress.single;
    expect(result.status, BudgetStatus.onTrack);
    expect(result.percentageUsed, lessThan(80));
  });

  test('exact limit is reached', () {
    final result = summary([expense(20000)]).progress.single;
    expect(result.status, BudgetStatus.limitReached);
    expect(result.remaining, 0);
    expect(result.percentageUsed, 100);
  });

  test('over budget preserves negative remaining and true percentage', () {
    final result = summary([expense(23000)]).progress.single;
    expect(result.status, BudgetStatus.exceeded);
    expect(result.remaining, -3000);
    expect(result.exceededAmount, 3000);
    expect(result.percentageUsed, closeTo(115, 0.00001));
  });

  test('budget without expenses is fully remaining', () {
    final result = summary([]).progress.single;
    expect(result.spent, 0);
    expect(result.remaining, 20000);
    expect(result.percentageUsed, 0);
    expect(result.status, BudgetStatus.onTrack);
  });

  test('income in the same category never consumes a budget', () {
    final result = summary([
      expense(5000),
      expense(50000, type: TransactionType.income),
    ]);
    expect(result.budgetedSpending, 5000);
    expect(result.totalMonthlySpending, 5000);
  });

  test('other months are excluded', () {
    expect(
      summary([expense(10000, month: 9), expense(5000)]).budgetedSpending,
      5000,
    );
  });

  test('other years are excluded', () {
    expect(
      summary([expense(8000, year: 2025), expense(5000)]).budgetedSpending,
      5000,
    );
  });

  test('category budgets count only their own expenses', () {
    final result = summary(
      [expense(5000), expense(3000, category: 'Travel')],
      budgets: [
        budget(),
        budget(category: 'Travel'),
      ],
    );
    expect(result.progress.map((item) => item.spent), [5000, 3000]);
  });

  test('uncategorized expenses are isolated and never double counted', () {
    final result = summary([
      expense(5000),
      expense(4000, category: 'Uncategorized'),
    ]);
    expect(result.budgetedSpending, 5000);
    expect(result.uncategorizedSpending, 4000);
    expect(result.unbudgetedSpending, 0);
    expect(result.totalMonthlySpending, 9000);
  });

  test('recognized category with no budget is unbudgeted', () {
    final result = summary([
      expense(5000),
      expense(3000, category: 'Shopping'),
    ]);
    expect(result.budgetedSpending, 5000);
    expect(result.unbudgetedSpending, 3000);
  });

  test(
    'monthly summary partitions all expense spending and counts statuses',
    () {
      final result = summary(
        [
          expense(12000),
          expense(5000, category: 'Travel'),
          expense(3000, category: 'Shopping'),
          expense(2000, category: 'Uncategorized'),
          expense(100000, type: TransactionType.income),
        ],
        budgets: [
          budget(),
          budget(category: 'Travel', limit: 10000),
        ],
      );
      expect(result.totalBudget, 30000);
      expect(result.budgetedSpending, 17000);
      expect(result.unbudgetedSpending, 3000);
      expect(result.uncategorizedSpending, 2000);
      expect(result.totalMonthlySpending, 22000);
      expect(result.budgetRemaining, 13000);
      expect(result.percentageUsed, closeTo(56.6667, 0.001));
      expect(result.activeBudgetCount, 2);
      expect(result.count(BudgetStatus.onTrack), 2);
      expect(
        result.totalMonthlySpending,
        result.budgetedSpending +
            result.unbudgetedSpending +
            result.uncategorizedSpending,
      );
    },
  );

  test('floating point noise and sub-paisa differences are limit reached', () {
    for (final spent in [20000 - 1e-8, 20000 + 1e-8, 19999.995, 20000.005]) {
      expect(BudgetCalculator.status(spent, 20000), BudgetStatus.limitReached);
    }
    expect(BudgetCalculator.status(20000.02, 20000), BudgetStatus.exceeded);
    expect(BudgetCalculator.status(19999.98, 20000), BudgetStatus.nearLimit);
  });

  test('month navigation crosses year boundaries', () {
    expect(
      BudgetCalculator.shiftMonth(DateTime(2026, 12), 1),
      DateTime(2027, 1),
    );
    expect(
      BudgetCalculator.shiftMonth(DateTime(2027, 1), -1),
      DateTime(2026, 12),
    );
  });

  test('only budgets from selected month and year are included', () {
    final result = summary(
      [expense(5000)],
      budgets: [budget(), budget(month: 9), budget(year: 2025)],
    );
    expect(result.totalBudget, 20000);
    expect(result.activeBudgetCount, 1);
  });

  test('no budgets retains all spending and reports zero usage', () {
    final result = summary([
      expense(5000),
      expense(2000, category: 'Uncategorized'),
    ], budgets: []);
    expect(result.totalBudget, 0);
    expect(result.budgetedSpending, 0);
    expect(result.budgetRemaining, 0);
    expect(result.percentageUsed, 0);
    expect(result.unbudgetedSpending, 5000);
    expect(result.uncategorizedSpending, 2000);
    expect(result.totalMonthlySpending, 7000);
  });

  test('unknown stored category remains uncategorized without guessing', () {
    final result = summary([
      expense(3000, category: 'Unknown merchant category'),
    ]);
    expect(result.uncategorizedSpending, 3000);
    expect(result.budgetedSpending, 0);
    expect(result.unbudgetedSpending, 0);
  });

  test(
    'editing or deleting transactions and budgets recalculates derived totals',
    () {
      final original = expense(17000);
      expect(
        summary([original]).progress.single.status,
        BudgetStatus.nearLimit,
      );
      expect(
        summary([original.copyWith(amount: 23000)]).progress.single.status,
        BudgetStatus.exceeded,
      );
      expect(
        summary(
          [original],
          budgets: [budget(limit: 25000)],
        ).progress.single.status,
        BudgetStatus.onTrack,
      );
      expect(
        summary([original.copyWith(category: 'Shopping')]).unbudgetedSpending,
        17000,
      );
      expect(
        summary([
          original.copyWith(date: DateTime(2026, 11)),
        ]).totalMonthlySpending,
        0,
      );
      expect(summary([original], budgets: []).unbudgetedSpending, 17000);
      expect(summary([]).budgetedSpending, 0);
    },
  );

  test('summary counts each warning status separately', () {
    final result = summary(
      [
        expense(16000),
        expense(20000, category: 'Travel'),
        expense(23000, category: 'Bills'),
      ],
      budgets: [
        budget(),
        budget(category: 'Travel'),
        budget(category: 'Bills'),
      ],
    );
    expect(result.count(BudgetStatus.nearLimit), 1);
    expect(result.count(BudgetStatus.limitReached), 1);
    expect(result.count(BudgetStatus.exceeded), 1);
  });

  test('future month does not consume previous month expenses', () {
    final result = BudgetCalculator.summarize(
      budgets: [budget(month: 11)],
      transactions: [expense(12000)],
      month: 11,
      year: 2026,
    );
    expect(result.progress.single.spent, 0);
    expect(result.progress.single.remaining, 20000);
  });
}
