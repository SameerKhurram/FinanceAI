import 'chat_intent.dart';
import 'chat_summary_router.dart';
import 'financial_month.dart';

/// Recognizes explicit monthly operations without a provider call.
class FinancialChatPlanner {
  static bool _has(String pattern, String text) =>
      RegExp(pattern, caseSensitive: false).hasMatch(text);

  static const clarify = ChatIntent(
    'clarification',
    [],
    'unsupported',
    needsClarification: true,
  );

  static ChatIntent? plan(
    String question,
    DateTime reference,
    ChatIntent? previous, {
    List<String> recentCategories = const [],
  }) {
    final text = question.toLowerCase().trim();
    if (_has(
      r'\b(?:how can|how should|advice|tips|what is an?|predict|forecast)\b',
      text,
    )) {
      return null;
    }
    final cats = ChatSummaryRouter.categoriesIn(question).toList();
    final budget = _has(r'\bbudgets?\b', text);
    final spending = _has(
      r'\b(?:spend|spent|spending|expenses?|costs?)\b',
      text,
    );
    final compare = _has(
      r'\b(?:compare|compared|versus|vs|higher|more|difference)\b',
      text,
    );
    final highest = _has(r'\b(?:most|highest|largest|biggest)\b', text);
    final utilization =
        budget &&
        _has(r'\b(?:almost|exhausted|used|utilization|closest)\b', text);
    final periodOnly = _has(
      r'^(?:and (?:on|for)|what about|i meant|only on)\b',
      text,
    );
    final months = <String>[];
    if (_has(r'\bthis month\b', text)) months.add('current_month');
    if (_has(r'\b(?:last|previous) month\b', text)) {
      months.add('previous_month');
    }
    final named = RegExp(
      r'\b(january|february|march|april|may|june|july|august|september|october|november|december)(?:\s+(\d{4}))?\b',
      caseSensitive: false,
    ).allMatches(text);
    for (final match in named) {
      if (match[1]!.toLowerCase() == 'may' &&
          !_has(r'\b(?:in|during|for) may\b', text)) {
        continue;
      }
      final month =
          FinancialMonth.names.indexWhere(
            (name) => name.toLowerCase() == match[1]!.toLowerCase(),
          ) +
          1;
      var year = int.tryParse(match[2] ?? '') ?? reference.toLocal().year;
      if (match[2] == null && month > reference.toLocal().month) year--;
      months.add('$year-${month.toString().padLeft(2, '0')}');
    }
    final unsupported =
        _has(
          r'\b(?:next|past) (?:\d+ )?(?:days?|weeks?|quarters?|years?|months?)\b|'
          r'\b(?:last|previous) (?:\d+ )?(?:days?|weeks?|quarters?|years?)\b|'
          r'\b(?:last|previous) \d+ months?\b|'
          r'\b(?:today|yesterday|tomorrow|this (?:week|year|quarter)|since|between)\b',
          text,
        ) ||
        (_has(r'\b\d{4}\b', text) && named.isEmpty);
    if (unsupported && (spending || budget || compare || periodOnly)) {
      return clarify;
    }
    final resolved = <String>[];
    for (final token in months) {
      final month = FinancialMonth.resolve(token, reference);
      if (month == null) return clarify;
      final key = month.index == FinancialMonth.current(reference).index
          ? 'current_month'
          : month.key;
      if (!resolved.contains(key)) resolved.add(key);
    }
    if (resolved.length > 2) return clarify;
    final period = resolved.isNotEmpty
        ? resolved.first
        : (periodOnly || _has(r'^which (?:was|is) higher', text))
        ? previous?.period ?? 'current_month'
        : 'current_month';
    if (resolved.length > 1 && (cats.length > 1 || budget)) return clarify;
    if (budget && utilization) {
      return ChatIntent('budget_utilization', const [], period);
    }
    if (budget && compare) {
      return cats.length == 2
          ? ChatIntent('budget_comparison', cats, period)
          : clarify;
    }
    if (!budget && compare && cats.length == 2) {
      return ChatIntent('category_comparison', cats, period);
    }
    if (!budget &&
        compare &&
        cats.length < 2 &&
        resolved.length < 2 &&
        {
          'category_spending',
          'category_comparison',
        }.contains(previous?.operation)) {
      final candidates = <String>{...cats, ...recentCategories}.toList();
      if (candidates.length == 2) {
        return ChatIntent('category_comparison', candidates, previous!.period);
      }
    }
    if (!budget && highest && (spending || text.contains('category'))) {
      return ChatIntent('category_highest', const [], period);
    }
    if (!budget && compare && resolved.length == 2) {
      if (cats.isEmpty &&
          previous != null &&
          !spending &&
          !{
            'spending',
            'category_spending',
            'period_comparison',
          }.contains(previous.operation)) {
        return clarify;
      }
      final category = cats.isNotEmpty
          ? cats
          : (!spending &&
                    previous?.operation == 'category_spending' &&
                    !_has(r'\b(?:total|overall|all categories)\b', text)
                ? previous!.categories
                : const <String>[]);
      if (category.length > 1) return clarify;
      return ChatIntent(
        'period_comparison',
        category,
        resolved.first,
        comparisonPeriod: resolved.last,
      );
    }
    if (!budget && compare && _has(r'\b(?:more|higher|difference)\b', text)) {
      return clarify;
    }
    if (periodOnly &&
        resolved.isNotEmpty &&
        !spending &&
        !budget &&
        cats.isEmpty) {
      if (previous == null ||
          previous.needsClarification ||
          {
            'advice',
            'clarification',
            'savings_progress',
            'period_comparison',
          }.contains(previous.operation)) {
        return clarify;
      }
      return ChatIntent(previous.operation, previous.categories, period);
    }
    if (periodOnly &&
        cats.length == 1 &&
        !spending &&
        !budget &&
        previous != null &&
        previous.period != 'current_month' &&
        {
          'category_spending',
          'spending',
          'budget_status',
        }.contains(previous.operation)) {
      return ChatIntent(
        previous.operation == 'budget_status'
            ? 'budget_status'
            : 'category_spending',
        cats,
        previous.period,
      );
    }
    if (resolved.isNotEmpty && period != 'current_month') {
      if (budget) {
        return cats.length <= 1
            ? ChatIntent('budget_status', cats, period)
            : clarify;
      }
      if (spending) {
        if (cats.length > 1) return clarify;
        return ChatIntent(
          cats.length == 1 ? 'category_spending' : 'spending',
          cats,
          period,
        );
      }
      if (_has(r'\bincome\b', text)) {
        return ChatIntent('income', const [], period);
      }
      if (_has(r'\b(?:cash flow|surplus|deficit)\b', text)) {
        return ChatIntent('cash_flow', const [], period);
      }
      // Let the intent service interpret natural wording not covered locally.
      return null;
    }
    return null;
  }
}
