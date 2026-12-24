import 'financial_summary_service.dart';
import '../models/expense_category.dart';

enum FinancialQuestionTopic { spending, budget }

/// Keyword routing keeps personal data selection deterministic and local.
class ChatSummaryRouter {
  static const _aliases = <String, String>{
    'transport': 'Travel',
    'transportation': 'Travel',
    'groceries': 'Food',
    'grocery': 'Food',
    'healthcare': 'Health',
    'medical': 'Health',
    'utilities': 'Bills',
    'transfers': 'Transfer',
  };

  static bool isCategoryName(String text) {
    final name = text.trim().toLowerCase();
    return _aliases.containsKey(name) ||
        ExpenseCategories.all.any(
          (category) => category.name.toLowerCase() == name,
        );
  }

  static Set<String> categoriesIn(String question) {
    final names = {
      for (final category in ExpenseCategories.all)
        category.name.toLowerCase(): category.name,
      ..._aliases,
    };
    return {
      for (final entry in names.entries)
        if ((entry.key != 'other' ||
                RegExp(
                  r'\b(?:on other|other category|other budget)\b',
                  caseSensitive: false,
                ).hasMatch(question)) &&
            RegExp(
              r'(^|[^a-z0-9])' + RegExp.escape(entry.key) + r'(?=$|[^a-z0-9])',
              caseSensitive: false,
            ).hasMatch(question))
          entry.value,
    };
  }

  static FinancialQuestionTopic? topicFor(String question) {
    final text = question.toLowerCase();
    if (_containsAny(text, const [
      'how can',
      'how should',
      'what is a ',
      'advice',
      'tips',
    ])) {
      return null;
    }
    if (_containsAny(text, const ['budget', 'spending limit'])) {
      return FinancialQuestionTopic.budget;
    }
    if (_containsAny(text, const [
      'spend',
      'spent',
      'expense',
      'spending',
      'breakdown',
    ])) {
      return FinancialQuestionTopic.spending;
    }
    return null;
  }

  static bool isCorrection(String question) => RegExp(
    r'^\s*(?:i (?:said|meant|mean)\b|only\b|just\b|actually (?:only|just|on|for)\b)',
    caseSensitive: false,
  ).hasMatch(question);

  static Set<FinancialSummarySection> sectionsFor(String question) {
    final text = question.toLowerCase();
    final sections = <FinancialSummarySection>{};
    final namedCategory = categoriesIn(question).isNotEmpty;
    final topic = topicFor(question);
    if (namedCategory && topic == FinancialQuestionTopic.spending) {
      sections.add(FinancialSummarySection.expensesByCategory);
    }
    if (RegExp(r'^\s*what is (?:a|an)\b').hasMatch(text)) return sections;

    if (_containsAny(text, const [
      'my savings goal',
      'my savings goals',
      'my savings progress',
      'my goals progressing',
      'savings goals progress',
      'savings goal progress',
      'saved toward my goal',
      'saved toward my goals',
      'how much have i saved',
      'how much do i still need to save',
      'what is my remaining savings target',
      'remaining savings target',
      'check my savings goal',
    ])) {
      sections.add(FinancialSummarySection.savingsGoals);
    }
    if (_containsAny(text, const [
      'budget',
      'spending limit',
      'budget left',
      'budget remaining',
    ])) {
      sections.add(FinancialSummarySection.budgets);
    }
    if (_containsAny(text, const [
      'category',
      'categories',
      'biggest expense',
      'highest expense',
      'expense breakdown',
      'analyze expenses',
      'analyse expenses',
    ])) {
      sections.add(FinancialSummarySection.expensesByCategory);
    }
    if (!(namedCategory && topic == FinancialQuestionTopic.spending) &&
        _containsAny(text, const [
          'income',
          'surplus',
          'deficit',
          'spend',
          'spent',
          'spending',
          'expenses',
          'expense',
          'cash flow',
          'afford',
          'monthly total',
        ])) {
      sections.add(FinancialSummarySection.cashFlow);
    }
    if (text.contains('analyze expenses') ||
        text.contains('analyse expenses')) {
      sections.add(FinancialSummarySection.expensesByCategory);
    }
    return sections;
  }

  static bool _containsAny(String text, List<String> phrases) =>
      phrases.any(text.contains);
}
