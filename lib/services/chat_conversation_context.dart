import 'chat_summary_router.dart';
import 'chat_intent.dart';
import 'financial_summary_service.dart';

enum ConversationAction { send, clarify, compare }

/// Only routing metadata is retained. No messages or financial amounts.
class FinancialConversationTurn {
  const FinancialConversationTurn(
    this.topic,
    this.categories,
    this.time, {
    this.isComparison = false,
    this.period = 'current_month',
  });
  final FinancialQuestionTopic topic;
  final List<String> categories;
  final DateTime time;
  final bool isComparison;
  final String period;
}

class ConversationResolution {
  const ConversationResolution(
    this.action,
    this.question, {
    this.topic,
    this.categories = const [],
    this.replacesPrevious = false,
    this.period = 'current_month',
  });
  final ConversationAction action;
  final String question;
  final FinancialQuestionTopic? topic;
  final List<String> categories;
  final bool replacesPrevious;
  final String period;
}

class ChatConversationContext {
  ChatConversationContext({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final List<FinancialConversationTurn> _turns = [];
  ChatIntent? _intent;
  DateTime? _intentTime;
  static const lifetime = Duration(minutes: 15);

  List<FinancialConversationTurn> get turns => List.unmodifiable(_turns);

  void clear() {
    _turns.clear();
    _intent = null;
    _intentTime = null;
  }

  ChatIntent? get intentContext {
    _expire();
    return _intent;
  }

  Map<String, Object?>? get intentContextJson {
    final base = intentContext?.contextJson;
    if (base == null) return null;
    final recent = <String>[];
    for (final turn in _turns.reversed) {
      if (turn.topic != FinancialQuestionTopic.spending ||
          turn.period != _intent?.period ||
          turn.categories.isEmpty) {
        break;
      }
      for (final category in turn.categories) {
        if (!recent.contains(category)) recent.add(category);
        if (recent.length == 2) break;
      }
      if (recent.length == 2) break;
    }
    return {...base, 'recent_categories': recent};
  }

  void rememberIntent(ChatIntent? intent) {
    if (intent?.contextJson == null) {
      _intent = null;
      _intentTime = null;
    } else {
      _intent = intent;
      _intentTime = _now();
    }
  }

  void _expire() {
    final intentTime = _intentTime;
    if (intentTime != null &&
        (_now().difference(intentTime) >= lifetime ||
            _now().isBefore(intentTime) ||
            _now().year != intentTime.year ||
            _now().month != intentTime.month)) {
      clear();
      return;
    }
    if (_turns.isNotEmpty &&
        (_now().difference(_turns.last.time) >= lifetime ||
            _now().isBefore(_turns.last.time) ||
            _now().year != _turns.last.time.year ||
            _now().month != _turns.last.time.month)) {
      clear();
    }
  }

  static bool _matches(String pattern, String text) =>
      RegExp(pattern, caseSensitive: false).hasMatch(text);

  ConversationResolution resolve(String input) {
    _expire();
    final categories = ChatSummaryRouter.categoriesIn(input).toList();
    final topic = ChatSummaryRouter.topicFor(input);
    final correction = ChatSummaryRouter.isCorrection(input);
    final fragment =
        correction || _matches(r'^\s*(?:and (?:on|for)\b|what about\b)', input);
    final comparison = _matches(
      r'^\s*(?:which (?:category|one) (?:was|is|had|has|spent)|compare\b)',
      input,
    );
    final unsupportedPeriod = _matches(
      r'\b(?:last|previous|next|past) (?:month|year|week|quarter)\b|'
      r'\b(?:this|next) (?:year|week|quarter)\b|\b20\d{2}\b|'
      r'\b(?:today|yesterday|tomorrow|last \d+ days?)\b|'
      r'\b(?:january|february|march|april|may|june|july|august|september|october|november|december)\b',
      input,
    );
    const clarify =
        'Which spending or budget question and category should I check?';
    if (unsupportedPeriod && (topic != null || fragment || comparison)) {
      clear();
      return const ConversationResolution(
        ConversationAction.clarify,
        'I can check the current month here. Please specify a current-month question.',
      );
    }
    if (comparison) {
      final last = _turns.isEmpty ? null : _turns.last;
      final candidates = <String>[];
      if (categories.isNotEmpty) {
        candidates.addAll(categories);
      } else if (last?.topic == FinancialQuestionTopic.spending) {
        for (final turn in _turns.reversed) {
          if (turn.topic != FinancialQuestionTopic.spending ||
              turn.categories.isEmpty) {
            break;
          }
          for (final category in turn.categories) {
            if (!candidates.contains(category)) candidates.add(category);
          }
          if (candidates.length >= 2) break;
        }
      }
      if (candidates.length != 2 ||
          (topic != null && topic != FinancialQuestionTopic.spending) ||
          (topic == null && last?.topic != FinancialQuestionTopic.spending)) {
        return const ConversationResolution(
          ConversationAction.clarify,
          'Which two spending categories should I compare?',
        );
      }
      return ConversationResolution(
        ConversationAction.compare,
        input,
        topic: FinancialQuestionTopic.spending,
        categories: candidates,
      );
    }
    if (fragment && (topic == null || correction)) {
      final previous = topic ?? (_turns.isEmpty ? null : _turns.last.topic);
      if (categories.length != 1 || previous == null) {
        return const ConversationResolution(
          ConversationAction.clarify,
          clarify,
        );
      }
      final category = categories.single;
      final question = previous == FinancialQuestionTopic.budget
          ? 'How much of my $category budget remains this month?'
          : 'How much did I spend on $category this month?';
      return ConversationResolution(
        ConversationAction.send,
        question,
        topic: previous,
        categories: [category],
        replacesPrevious: correction,
      );
    }
    if (topic == null) {
      clear();
      return ConversationResolution(ConversationAction.send, input);
    }
    return ConversationResolution(
      ConversationAction.send,
      input,
      topic: topic,
      categories: categories,
    );
  }

  /// Commit only after a successful response.
  void remember(ConversationResolution resolution) {
    _expire();
    final topic = resolution.topic;
    if (topic == null) {
      clear();
      return;
    }
    if (_turns.isNotEmpty && _turns.last.topic != topic) clear();
    if (resolution.replacesPrevious && _turns.isNotEmpty) _turns.removeLast();
    _turns.add(
      FinancialConversationTurn(
        topic,
        List.unmodifiable(resolution.categories),
        _now(),
        isComparison: resolution.action == ConversationAction.compare,
        period: resolution.period,
      ),
    );
    if (_turns.length > 3) _turns.removeAt(0);
  }

  /// Compare only complete, available aggregates for the current month.
  static String comparisonAnswer(
    List<String> categories,
    FinancialSummary summary,
  ) {
    if (categories.length != 2) return 'Please specify two categories.';
    final data = summary.expensesByCategory;
    if (data == null || data.state != SummaryDataState.available) {
      return 'I cannot compare categories because complete spending data is unavailable.';
    }
    final amounts = <double>[];
    for (final category in categories) {
      final matches = data.items.where(
        (item) => item.category.toLowerCase() == category.toLowerCase(),
      );
      if (matches.length != 1 ||
          !matches.single.amount.isFinite ||
          matches.single.amount < 0) {
        return 'I do not have a reliable spending amount for $category to compare.';
      }
      amounts.add(matches.single.amount);
    }
    final first = formatFinancialSummaryAmount(amounts[0]);
    final second = formatFinancialSummaryAmount(amounts[1]);
    final firstCategory = categories[0];
    final secondCategory = categories[1];
    if (amounts[0] == amounts[1]) {
      return '$firstCategory and $secondCategory both show $first in spending this month.';
    }
    final higher = amounts[0] > amounts[1] ? categories[0] : categories[1];
    return '$higher was higher this month. $firstCategory: $first. $secondCategory: $second.';
  }
}
