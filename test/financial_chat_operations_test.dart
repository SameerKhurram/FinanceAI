import 'package:ai_finance_app/services/chat_intent.dart';
import 'package:ai_finance_app/services/financial_chat_operations.dart';
import 'package:ai_finance_app/services/financial_chat_planner.dart';
import 'package:ai_finance_app/services/financial_month.dart';
import 'package:ai_finance_app/services/financial_summary_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 1, 10, 12);
  final january = FinancialMonth.resolve('current_month', now)!;
  final december = FinancialMonth.resolve('previous_month', now)!;

  FinancialSummary summary(String period, double food, double travel) =>
      FinancialSummary(
        period: period,
        cashFlow: CashFlowSummary(
          state: SummaryDataState.available,
          income: 10000,
          expenses: food + travel,
          surplus: 10000 - food - travel,
        ),
        expensesByCategory: CategoryExpenseSummary(
          state: SummaryDataState.available,
          items: [
            CategoryExpense(category: 'Food', amount: food),
            CategoryExpense(category: 'Travel', amount: travel),
          ],
        ),
      );

  test(
    'months cross year boundaries and reject future or excessive history',
    () {
      expect(december.key, '2025-12');
      expect(FinancialMonth.resolve('2025-01', now)?.key, '2025-01');
      expect(FinancialMonth.resolve('2024-12', now), isNull);
      expect(FinancialMonth.resolve('2026-02', now), isNull);
      expect(FinancialMonth.resolve('2025-13', now), isNull);
      expect(
        FinancialMonth.zonedReference(now),
        matches(RegExp(r'[+-]\d\d:\d\d$')),
      );
    },
  );

  test('plans historical questions, aliases and follow-ups', () {
    final first = FinancialChatPlanner.plan(
      'How much did I spend on Food last month?',
      now,
      null,
    )!;
    expect(first.operation, 'category_spending');
    expect(first.period, '2025-12');
    final follow = FinancialChatPlanner.plan('And on transport?', now, first)!;
    expect(follow.categories, ['Travel']);
    expect(follow.period, '2025-12');
    final thisMonth = FinancialChatPlanner.plan(
      'What about this month?',
      now,
      follow,
    )!;
    expect(thisMonth.categories, ['Travel']);
    expect(thisMonth.period, 'current_month');
    final named = FinancialChatPlanner.plan(
      'What were my expenses in November?',
      now,
      null,
    )!;
    expect(named.period, '2025-11');
    expect(
      FinancialChatPlanner.plan(
        'How much did I spend last year?',
        now,
        null,
      )!.needsClarification,
      isTrue,
    );
  });

  test('category comparisons and highest use actual totals and aliases', () {
    final plan = FinancialChatPlanner.plan(
      'Compare groceries and transport spending',
      now,
      null,
    )!;
    expect(plan.operation, 'category_comparison');
    expect(plan.categories.toSet(), {'Food', 'Travel'});
    final data = summary(january.key, 1200, 500);
    final answer = FinancialChatOperations.answer(plan, january, data);
    expect(answer, contains('Food spending was'));
    expect(answer, contains('700'));
    final highest = FinancialChatPlanner.plan(
      'Which category did I spend the most on?',
      now,
      null,
    )!;
    expect(
      FinancialChatOperations.answer(highest, january, data),
      contains('Food'),
    );
    final missing = FinancialChatOperations.answer(
      const ChatIntent('category_comparison', [
        'Food',
        'Health',
      ], 'current_month'),
      january,
      data,
    );
    expect(missing, contains('higher than Health'));
    expect(missing, contains('0'));
  });

  test('compares months without substituting current data', () {
    final plan = FinancialChatPlanner.plan(
      'Compare this month with last month',
      now,
      null,
    )!;
    expect(plan.operation, 'period_comparison');
    final answer = FinancialChatOperations.answer(
      plan,
      january,
      summary(january.key, 1200, 500),
      comparisonMonth: december,
      comparisonSummary: summary(december.key, 500, 200),
    );
    expect(answer, contains('1,000'));
    expect(
      FinancialChatOperations.answer(
        plan,
        january,
        summary(january.key, 1200, 500),
        comparisonMonth: december,
        comparisonSummary: summary(january.key, 500, 200),
      ),
      contains('unavailable'),
    );
  });

  test(
    'budget comparison, overspending and utilization use period budgets',
    () {
      final data = FinancialSummary(
        period: december.key,
        budgets: const BudgetSummary(
          state: SummaryDataState.available,
          items: [
            BudgetSummaryItem(
              category: 'Food',
              limit: 1000,
              spent: 1200,
              remaining: -200,
              status: 'exceeded',
            ),
            BudgetSummaryItem(
              category: 'Travel',
              limit: 2000,
              spent: 1600,
              remaining: 400,
              status: 'nearLimit',
            ),
          ],
        ),
      );
      final comparison = FinancialChatPlanner.plan(
        'Compare Food and Travel budgets last month',
        now,
        null,
      )!;
      expect(comparison.operation, 'budget_comparison');
      final answer = FinancialChatOperations.answer(comparison, december, data);
      expect(answer, contains('over by'));
      expect(answer, contains('remaining'));
      final utilization = FinancialChatPlanner.plan(
        'Which budget is almost exhausted last month?',
        now,
        null,
      )!;
      final most = FinancialChatOperations.answer(utilization, december, data);
      expect(most, contains('Food'));
      expect(most, isNot(contains('Travel')));
      expect(
        FinancialChatOperations.answer(
          const ChatIntent('budget_status', ['Health'], '2025-12'),
          december,
          data,
        ),
        contains('No budget'),
      );
    },
  );

  test('empty and unavailable data remain distinct', () {
    const plan = ChatIntent('category_spending', ['Food'], 'current_month');
    final empty = FinancialSummary(
      period: january.key,
      expensesByCategory: const CategoryExpenseSummary(
        state: SummaryDataState.noRecords,
      ),
    );
    final unavailable = FinancialSummary(
      period: january.key,
      expensesByCategory: const CategoryExpenseSummary.unavailable(),
    );
    expect(FinancialChatOperations.answer(plan, january, empty), contains('0'));
    expect(
      FinancialChatOperations.answer(plan, january, unavailable),
      contains('unavailable'),
    );
  });

  test('malformed and out-of-range intents are rejected', () {
    final base = {
      'operation': 'period_comparison',
      'categories': <String>[],
      'period': 'current_month',
      'comparison_period': 'previous_month',
      'references_context': false,
      'needs_clarification': false,
    };
    expect(
      ChatIntent.parse(base, reference: now).comparisonPeriod,
      'previous_month',
    );
    for (final bad in [
      {...base, 'comparison_period': '2026-02'},
      {...base, 'comparison_period': '2026-01'},
      {...base, 'comparison_period': '2024-12'},
      {...base, 'comparison_period': '2025-13'},
      {...base, 'extra': 'x'},
    ]) {
      expect(
        () => ChatIntent.parse(bad, reference: now),
        throwsFormatException,
      );
    }
  });
}
