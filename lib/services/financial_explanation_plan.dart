import 'chat_intent.dart';
import 'chat_summary_router.dart';
import 'financial_month.dart';
import 'financial_summary_service.dart';

class FinancialExplanationPlan {
  const FinancialExplanationPlan(
    this.mode,
    this.month, {
    this.comparison,
    this.category,
    this.detail = false,
  });
  final String mode;
  final FinancialMonth? month;
  final FinancialMonth? comparison;
  final String? category;
  final bool detail;

  bool get needsClarification =>
      mode == 'clarify' ||
      month == null ||
      (mode == 'change' && comparison == null);

  Set<FinancialSummarySection> get sections => switch (mode) {
    'change' => {
      category == null
          ? FinancialSummarySection.cashFlow
          : FinancialSummarySection.expensesByCategory,
    },
    'focus' ||
    'pattern' ||
    'reduce' => {FinancialSummarySection.expensesByCategory},
    'budget' => {FinancialSummarySection.budgets},
    'save' || 'situation' => {FinancialSummarySection.cashFlow},
    _ => {},
  };

  static FinancialExplanationPlan? fromQuestion(
    String question,
    DateTime reference,
    ChatIntent? previous,
  ) {
    final text = question.toLowerCase().trim();
    bool has(String pattern) => RegExp(pattern).hasMatch(text);
    String? mode;
    if (has(r'^why\b') &&
        has(
          r'\b(?:spending|spend|spent|higher|lower|increase|increased|decrease|decreased|rose|fell)\b',
        )) {
      mode = 'change';
    } else if (has(r'\b(?:which|what) category\b') &&
        has(r'\b(?:focus|prioritize|prioritise)\b')) {
      mode = 'focus';
    } else if (has(r'\b(?:how can|how should|ways to|tips to)\b') &&
        has(r'\bbudget\b')) {
      mode = 'budget';
    } else if (has(r'\b(?:how can|how should|ways to|tips to)\b') &&
        has(r'\bsave\b')) {
      mode = 'save';
    } else if (has(r'\b(?:how can|how should|ways to)\b') &&
        has(r'\b(?:reduce|cut|lower)\b') &&
        (has(r'\b(?:spending|expenses|spend|it|that|this)\b') ||
            previous != null)) {
      mode = 'reduce';
    } else if (has(r'\b(?:spending pattern|spending patterns)\b') &&
        has(r'\b(?:suggest|explain|mean)\b')) {
      mode = 'pattern';
    } else if (has(r'\bexplain\b') &&
        has(r'\b(?:my financial situation|my finances|my cash flow)\b')) {
      mode = 'situation';
    }
    if (mode == null) return null;
    if (has(
      r'\b(?:next|last|past|previous|this) (?:week|year|quarter|day)s?\b|\b(?:today|yesterday|tomorrow|since|between)\b',
    )) {
      return const FinancialExplanationPlan('clarify', null);
    }
    final cats = ChatSummaryRouter.categoriesIn(question).toList();
    if (cats.length > 1) return const FinancialExplanationPlan('clarify', null);
    final contextual = {
      'spending',
      'category_spending',
      'period_comparison',
    }.contains(previous?.operation);
    final refersBack = has(r'\b(?:it|that|this|higher|lower)\b');
    final category = cats.isNotEmpty
        ? cats.single
        : mode != 'focus' &&
              refersBack &&
              contextual &&
              previous!.categories.length == 1
        ? previous.categories.single
        : null;
    if (mode == 'reduce' && category == null && has(r'\b(?:it|that|this)\b')) {
      return const FinancialExplanationPlan('clarify', null);
    }
    if (mode == 'change' &&
        has(r'\b(?:it|was|that)\b') &&
        !contextual &&
        !has(r'\bspending\b')) {
      return const FinancialExplanationPlan('clarify', null);
    }
    final current = FinancialMonth.current(reference);
    final named = RegExp(
      r'\b(?:in|during|for) (january|february|march|april|may|june|july|august|september|october|november|december)(?: (\d{4}))?\b',
    ).firstMatch(text);
    FinancialMonth? namedMonth() {
      if (named == null) return null;
      final number =
          FinancialMonth.names.indexWhere((n) => n.toLowerCase() == named[1]) +
          1;
      var year = int.tryParse(named[2] ?? '') ?? reference.toLocal().year;
      if (named[2] == null && number > reference.toLocal().month) year--;
      return FinancialMonth.resolve(
        '$year-${number.toString().padLeft(2, '0')}',
        reference,
      );
    }

    if ((named != null && namedMonth() == null) ||
        (named == null && has(r'\b\d{4}\b'))) {
      return const FinancialExplanationPlan('clarify', null);
    }
    final selected = named != null
        ? namedMonth()
        : has(r'\bthis month\b')
        ? current
        : has(r'\b(?:last|previous) month\b')
        ? FinancialMonth.resolve('previous_month', reference)
        : refersBack && contextual
        ? FinancialMonth.resolve(previous!.period, reference)
        : current;
    if (selected == null) {
      return const FinancialExplanationPlan('clarify', null);
    }
    FinancialMonth? comparison;
    var month = selected;
    if (mode == 'change') {
      if (refersBack &&
          previous?.operation == 'period_comparison' &&
          previous!.comparisonPeriod != null &&
          !has(r'\b(?:this|last|previous) month\b')) {
        final other = FinancialMonth.resolve(
          previous.comparisonPeriod!,
          reference,
        );
        if (other == null) {
          return const FinancialExplanationPlan('clarify', null);
        }
        if (other.index > month.index) {
          comparison = month;
          month = other;
        } else {
          comparison = other;
        }
      } else {
        final prior = DateTime(month.year, month.month - 1, 15, 12);
        comparison = FinancialMonth.resolve(
          '${prior.year}-${prior.month.toString().padLeft(2, '0')}',
          reference,
        );
      }
    }
    return FinancialExplanationPlan(
      mode,
      month,
      comparison: comparison,
      category:
          {'change', 'reduce', 'focus', 'pattern', 'budget'}.contains(mode)
          ? category
          : null,
      detail: has(r'\b(?:detail|detailed|explain thoroughly|step.by.step)\b'),
    );
  }
}
