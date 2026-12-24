import 'chat_intent.dart';
import 'financial_month.dart';
import 'financial_summary_service.dart';

/// Renders financial answers from bounded monthly aggregates only.
class FinancialChatOperations {
  static bool handles(ChatIntent intent) =>
      intent.operation == 'category_comparison' ||
      intent.operation == 'category_highest' ||
      intent.operation == 'period_comparison' ||
      intent.operation == 'budget_comparison' ||
      intent.operation == 'budget_utilization' ||
      (intent.period != 'current_month' &&
          intent.period != 'unspecified' &&
          intent.operation != 'clarification');

  static Set<FinancialSummarySection> sections(ChatIntent intent) {
    switch (intent.operation) {
      case 'category_comparison':
      case 'category_highest':
      case 'category_spending':
      case 'category_breakdown':
        return {FinancialSummarySection.expensesByCategory};
      case 'period_comparison':
        return {
          intent.categories.isEmpty
              ? FinancialSummarySection.cashFlow
              : FinancialSummarySection.expensesByCategory,
        };
      case 'budget_status':
      case 'budget_comparison':
      case 'budget_utilization':
        return {FinancialSummarySection.budgets};
      case 'spending':
      case 'income':
      case 'cash_flow':
        return {FinancialSummarySection.cashFlow};
      default:
        return {};
    }
  }

  static String _money(double value) => formatFinancialSummaryAmount(value);
  static bool _valid(double? value) =>
      value != null && value.isFinite && value >= 0;

  /// The caller checks the period of each loaded summary against its requested month.
  static String answer(
    ChatIntent intent,
    FinancialMonth month,
    FinancialSummary summary, {
    FinancialMonth? comparisonMonth,
    FinancialSummary? comparisonSummary,
  }) {
    if (summary.period != month.key ||
        (comparisonMonth != null &&
            comparisonSummary?.period != comparisonMonth.key)) {
      return 'The requested monthly data is unavailable.';
    }
    final label = month.label;
    double? categoryAmount(FinancialSummary data, String category) {
      final section = data.expensesByCategory;
      if (section == null ||
          (section.state != SummaryDataState.available &&
              section.state != SummaryDataState.noRecords)) {
        return null;
      }
      final items = section.items
          .where((item) => item.category == category)
          .toList();
      if (items.isEmpty) return 0;
      if (items.length != 1 || !_valid(items.single.amount)) return null;
      return items.single.amount;
    }

    double? total(FinancialSummary data, String? category) {
      if (category != null) return categoryAmount(data, category);
      final cash = data.cashFlow;
      if (cash == null ||
          (cash.state != SummaryDataState.available &&
              cash.state != SummaryDataState.noRecords) ||
          !_valid(cash.expenses)) {
        return null;
      }
      return cash.expenses;
    }

    switch (intent.operation) {
      case 'category_spending':
      case 'spending':
        final category = intent.categories.isEmpty
            ? null
            : intent.categories.single;
        final amount = total(summary, category);
        if (amount == null) return 'Spending data for $label is unavailable.';
        final scope = category == null ? '' : ' on $category';
        final when = intent.period == 'current_month'
            ? 'this month'
            : 'in $label';
        return 'You spent ${_money(amount)}$scope $when.';
      case 'income':
      case 'cash_flow':
        final cash = summary.cashFlow;
        if (cash == null ||
            (cash.state != SummaryDataState.available &&
                cash.state != SummaryDataState.noRecords) ||
            !_valid(cash.income) ||
            !_valid(cash.expenses) ||
            cash.surplus == null ||
            !cash.surplus!.isFinite) {
          return 'Cash flow data for $label is unavailable.';
        }
        if (intent.operation == 'income') {
          return 'Recorded income in $label was ${_money(cash.income!)}.';
        }
        final surplus = cash.surplus!;
        return 'In $label, income was ${_money(cash.income!)} and spending was '
            '${_money(cash.expenses!)}. The ${surplus < 0 ? 'deficit' : 'surplus'} was '
            '${_money(surplus.abs())}.';
      case 'category_breakdown':
      case 'category_highest':
      case 'category_comparison':
      case 'period_comparison':
        if (intent.operation == 'period_comparison') {
          if (comparisonMonth == null || comparisonSummary == null) {
            return 'Please specify two months.';
          }
          final category = intent.categories.isEmpty
              ? null
              : intent.categories.single;
          final a = total(summary, category);
          final b = total(comparisonSummary, category);
          if (a == null || b == null) {
            return 'Spending data for one or both months is unavailable.';
          }
          final difference = (a - b).abs();
          final scope = category == null ? 'Spending' : '$category spending';
          final result = a == b
              ? 'Both months were equal.'
              : '${a > b ? label : comparisonMonth.label} was higher by ${_money(difference)}.';
          return '$scope was ${_money(a)} in $label and ${_money(b)} in '
              '${comparisonMonth.label}. $result';
        }
        final data = summary.expensesByCategory;
        if (data == null ||
            data.state == SummaryDataState.unavailable ||
            data.state == SummaryDataState.partial ||
            data.items.any((item) => !_valid(item.amount))) {
          return 'Category spending data for $label is unavailable.';
        }
        if (intent.operation == 'category_comparison') {
          if (intent.categories.length != 2) {
            return 'Please specify two categories.';
          }
          final a = categoryAmount(summary, intent.categories[0]);
          final b = categoryAmount(summary, intent.categories[1]);
          if (a == null || b == null) {
            return 'Category spending data for $label is unavailable.';
          }
          final first = intent.categories[0];
          final second = intent.categories[1];
          if (a == b) return '$first and $second spending was equal in $label.';
          final higher = a > b ? first : second;
          final lower = a > b ? second : first;
          return '$higher spending was ${_money((a - b).abs())} higher than $lower in $label.';
        }
        if (data.items.isEmpty) return 'No expenses were recorded in $label.';
        if (intent.operation == 'category_highest') {
          final max = data.items
              .map((item) => item.amount)
              .reduce((a, b) => a > b ? a : b);
          final names = data.items
              .where((item) => item.amount == max)
              .map((item) => item.category)
              .join(', ');
          return 'Highest spending in $label was $names at ${_money(max)}.';
        }
        return 'Spending in $label. ${data.items.map((item) => '${item.category}: ${_money(item.amount)}').join('. ')}.';
      case 'budget_status':
      case 'budget_comparison':
      case 'budget_utilization':
        final budgets = summary.budgets;
        if (budgets == null ||
            budgets.state == SummaryDataState.unavailable ||
            budgets.state == SummaryDataState.partial) {
          return 'Budget data for $label is unavailable.';
        }
        if (budgets.items.isEmpty) {
          return 'No budgets were recorded for $label.';
        }
        if (budgets.items.any(
          (item) =>
              !_valid(item.limit) ||
              item.limit <= 0 ||
              !_valid(item.spent) ||
              !item.remaining.isFinite ||
              ((item.limit - item.spent) - item.remaining).abs() > 0.02,
        )) {
          return 'Budget data for $label is unavailable.';
        }
        var selected = budgets.items;
        if (intent.categories.isNotEmpty) {
          selected = budgets.items
              .where((item) => intent.categories.contains(item.category))
              .toList();
          final missing = intent.categories.where(
            (cat) => !selected.any((item) => item.category == cat),
          );
          if (missing.isNotEmpty) {
            return 'No budget was recorded for ${missing.join(', ')} in $label.';
          }
        }
        var prefix = 'Budgets for $label.';
        if (intent.operation == 'budget_utilization') {
          final max = selected
              .map((item) => item.spent / item.limit)
              .reduce((a, b) => a > b ? a : b);
          selected = selected
              .where((item) => (item.spent / item.limit - max).abs() < 0.000001)
              .toList();
          prefix = max < 0.8
              ? 'No budget was near its limit in $label. Closest to its limit:'
              : 'Closest to or furthest beyond its limit in $label:';
        }
        final details = selected
            .map((item) {
              final balance = item.remaining < 0
                  ? 'over by ${_money(-item.remaining)}'
                  : 'remaining ${_money(item.remaining)}';
              return '${item.category}: limit ${_money(item.limit)}, spent ${_money(item.spent)}, $balance';
            })
            .join('. ');
        if (intent.operation == 'budget_comparison') {
          if (selected.length != 2) {
            return 'Budget comparison data for $label is unavailable.';
          }
          final a = selected[0];
          final b = selected[1];
          return '$prefix $details. Differences in limits and spending: '
              '${_money((a.limit - b.limit).abs())} and ${_money((a.spent - b.spent).abs())}, respectively.';
        }
        return '$prefix $details.';
      default:
        return 'Please clarify your financial question.';
    }
  }
}
