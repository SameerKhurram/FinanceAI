import 'chat_summary_router.dart';
import 'financial_summary_service.dart';
import 'financial_month.dart';

/// Allowlisted routing metadata received from the intent endpoint.
class ChatIntent {
  const ChatIntent(
    this.operation,
    this.categories,
    this.period, {
    this.referencesContext = false,
    this.needsClarification = false,
    this.comparisonPeriod,
  });

  static const operations = {
    'spending',
    'category_spending',
    'income',
    'cash_flow',
    'category_breakdown',
    'category_comparison',
    'category_highest',
    'period_comparison',
    'budget_comparison',
    'budget_utilization',
    'budget_status',
    'savings_progress',
    'advice',
    'clarification',
  };
  static const categoriesAllowed = {
    'Food',
    'Travel',
    'Shopping',
    'Bills',
    'Health',
    'Education',
    'Entertainment',
    'Transfer',
    'Other',
    'Uncategorized',
  };
  final String operation;
  final List<String> categories;
  final String period;
  final bool referencesContext;
  final bool needsClarification;
  final String? comparisonPeriod;

  ChatIntent normalized(DateTime reference) {
    String normalize(String token) {
      if (token == 'unspecified' || token == 'current_month') {
        return 'current_month';
      }
      final month = FinancialMonth.resolve(token, reference);
      return month?.index == FinancialMonth.current(reference).index
          ? 'current_month'
          : month?.key ?? 'unsupported';
    }

    return ChatIntent(
      operation,
      categories,
      normalize(period),
      referencesContext: referencesContext,
      needsClarification: needsClarification,
      comparisonPeriod: comparisonPeriod == null
          ? null
          : normalize(comparisonPeriod!),
    );
  }

  /// Common forms already handled by the deterministic router.
  static bool isSimple(String question) {
    final text = question.trim().toLowerCase().replaceAll(
      RegExp(r'[?.!]+$'),
      '',
    );
    if (RegExp(r'^what is (?:a|an) \w+(?: \w+){0,5}$').hasMatch(text)) {
      return true;
    }
    if (RegExp(
      r'^(?:track my budget|how is my budget doing|am i over budget|'
      r'check my savings goal|analyze expenses|show my spending by category)$',
    ).hasMatch(text)) {
      return true;
    }
    if (RegExp(
      r'^how much did i spend(?: this month| on [a-z ]+)?(?: this month)?$',
    ).hasMatch(text)) {
      final match = RegExp(r' on (.+?)(?: this month)?$').firstMatch(text);
      return match == null || ChatSummaryRouter.isCategoryName(match[1]!);
    }
    final fragment = RegExp(
      r'^(?:i (?:said|meant|mean)(?: only)?(?: on| for)?|only(?: on| for)?|'
      r'just(?: on| for)?|actually (?:only|just|on|for)|and (?:on|for)|what about) (.+)$',
    ).firstMatch(text);
    if (fragment != null) {
      return ChatSummaryRouter.isCategoryName(fragment[1]!);
    }
    return RegExp(r'^which (?:category|one) (?:was|is) higher$').hasMatch(text);
  }

  factory ChatIntent.parse(Object? value, {DateTime? reference}) {
    final now = reference ?? DateTime.now();
    const fields = {
      'operation',
      'categories',
      'period',
      'references_context',
      'needs_clarification',
    };
    if (value is! Map ||
        !((value.keys.length == 5 && value.keys.every(fields.contains)) ||
            (value.keys.length == 6 &&
                value.keys.every({...fields, 'comparison_period'}.contains)))) {
      throw const FormatException('Invalid intent fields');
    }
    final op = value['operation'];
    final cats = value['categories'];
    final period = value['period'];
    final referencesContext = value['references_context'];
    final clarify = value['needs_clarification'];
    final comparison = value['comparison_period'];
    bool validPeriod(Object? p) =>
        p is String &&
        (p == 'unsupported' || FinancialMonth.resolve(p, now) != null);
    if (op is! String ||
        !operations.contains(op) ||
        cats is! List ||
        cats.length > 2 ||
        !cats.every((c) => c is String && categoriesAllowed.contains(c)) ||
        cats.toSet().length != cats.length ||
        period is! String ||
        !validPeriod(period) ||
        (comparison != null && !validPeriod(comparison)) ||
        referencesContext is! bool ||
        clarify is! bool) {
      throw const FormatException('Invalid intent values');
    }
    if ((op == 'category_spending' && cats.length != 1) ||
        (op == 'category_comparison' && cats.length != 2) ||
        (op == 'budget_comparison' && cats.length != 2) ||
        (op == 'period_comparison' &&
            (cats.length > 1 ||
                comparison == null ||
                period == 'unspecified' ||
                period == 'unsupported' ||
                comparison == 'unspecified' ||
                comparison == 'unsupported' ||
                FinancialMonth.resolve(period, now)?.key ==
                    FinancialMonth.resolve(comparison as String, now)?.key)) ||
        (op != 'period_comparison' && comparison != null) ||
        (op == 'savings_progress' &&
            period != 'current_month' &&
            period != 'unspecified') ||
        (op == 'budget_status' && cats.length > 1) ||
        (!{
              'category_spending',
              'category_comparison',
              'budget_status',
              'budget_comparison',
              'period_comparison',
            }.contains(op) &&
            cats.isNotEmpty) ||
        ((period == 'unsupported' || op == 'clarification') && !clarify)) {
      throw const FormatException('Inconsistent intent');
    }
    return ChatIntent(
      op,
      List<String>.unmodifiable(cats.cast<String>()),
      period,
      referencesContext: referencesContext,
      needsClarification: clarify,
      comparisonPeriod: comparison as String?,
    );
  }

  Map<String, Object?>? get contextJson {
    if (needsClarification ||
        period == 'unsupported' ||
        operation == 'advice' ||
        operation == 'clarification') {
      return null;
    }
    return {
      'operation': operation,
      'categories': categories,
      'period': period,
      if (comparisonPeriod != null) 'comparison_period': comparisonPeriod,
    };
  }

  String? get canonicalQuestion {
    if (needsClarification || period == 'unsupported') return null;
    switch (operation) {
      case 'spending':
        return 'How much did I spend this month?';
      case 'category_spending':
        return 'How much did I spend on ${categories.single} this month?';
      case 'income':
        return 'How much income did I receive this month?';
      case 'cash_flow':
        return 'What is my surplus or deficit this month?';
      case 'category_breakdown':
        return 'Show my spending by category this month.';
      case 'budget_status':
        return categories.isEmpty
            ? 'Track my budget this month'
            : 'How much of my ${categories.single} budget remains this month?';
      case 'savings_progress':
        return 'Check my savings goal progress';
      default:
        return null;
    }
  }

  static ChatIntent? fromLocal(
    String question, {
    List<String> comparisonCategories = const [],
  }) {
    if (comparisonCategories.length == 2) {
      return ChatIntent(
        'category_comparison',
        comparisonCategories,
        'current_month',
      );
    }
    final topic = ChatSummaryRouter.topicFor(question);
    final cats = ChatSummaryRouter.categoriesIn(question).toList();
    if (topic == FinancialQuestionTopic.budget && cats.length <= 1) {
      return ChatIntent('budget_status', cats, 'current_month');
    }
    if (topic == FinancialQuestionTopic.spending) {
      if (cats.length == 1) {
        return ChatIntent('category_spending', cats, 'current_month');
      }
      if (cats.isNotEmpty) return null;
      if (question.toLowerCase().contains('category') ||
          question.toLowerCase().contains('categories') ||
          question.toLowerCase().trim() == 'analyze expenses') {
        return const ChatIntent('category_breakdown', [], 'current_month');
      }
      return const ChatIntent('spending', [], 'current_month');
    }
    final sections = ChatSummaryRouter.sectionsFor(question);
    if (sections.contains(FinancialSummarySection.savingsGoals)) {
      return const ChatIntent('savings_progress', [], 'current_month');
    }
    return null;
  }
}
