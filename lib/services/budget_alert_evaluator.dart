import 'dart:developer' as developer;

import '../models/app_notification.dart';
import '../models/notification_preferences.dart';
import 'notification_service.dart';
import '../utils/budget_calculator.dart';

class BudgetAlertEvaluator {
  BudgetAlertEvaluator({
    required NotificationService notificationService,
    DateTime Function()? now,
  }) : _notificationService = notificationService,
       _now = now ?? DateTime.now;

  final NotificationService _notificationService;
  final DateTime Function() _now;
  final Map<String, int> _observedRanks = {};
  final Map<String, AppNotification> _pending = {};

  /// Evaluates only the current month. The first observation of a budget
  /// records its baseline and, if already over a threshold, queues only its
  /// highest applicable alert. Later observations queue newly crossed tiers.
  ///
  /// All persistence errors are contained here so budget display and edits are
  /// independent of notification availability.
  Future<void> evaluate(Iterable<BudgetProgress> progressItems) async {
    try {
      final now = _now();
      for (final progress in progressItems) {
        final budget = progress.budget;
        if (budget.id.trim().isEmpty ||
            budget.category.trim().isEmpty ||
            !budget.limit.isFinite ||
            budget.limit <= 0 ||
            !progress.spent.isFinite ||
            progress.spent < 0 ||
            budget.month < 1 ||
            budget.month > 12 ||
            budget.year != now.year ||
            budget.month != now.month) {
          continue;
        }

        // BudgetProgress.status delegates to BudgetCalculator, preserving its
        // 80% threshold and moneyEpsilon tolerance.
        final rank = _rank(progress.status);
        final stateKey = '${budget.year}-${budget.month}-${budget.id}';
        final previous = _observedRanks[stateKey];
        _observedRanks[stateKey] = rank;

        if (previous == null) {
          if (rank > 0) _queue(progress, rank);
        } else if (rank > previous) {
          for (
            var crossedRank = previous + 1;
            crossedRank <= rank;
            crossedRank++
          ) {
            _queue(progress, crossedRank);
          }
        }
      }

      await _flushPending();
    } on Object {
      developer.log(
        'Budget alert evaluation failed.',
        name: 'BudgetAlertEvaluator',
      );
    }
  }

  void _queue(BudgetProgress progress, int rank) {
    final budget = progress.budget;
    final event = switch (rank) {
      1 => NotificationEventType.budget80,
      2 => NotificationEventType.budget100,
      3 => NotificationEventType.budgetExceeded,
      _ => null,
    };
    if (event == null) return;

    final threshold = switch (rank) {
      1 => '80',
      2 => '100',
      _ => 'exceeded',
    };
    final month = budget.month.toString().padLeft(2, '0');
    final period = '${budget.year}-$month';
    final key = 'budget:${budget.id}:$period:$threshold';
    final copy = switch (rank) {
      1 => (
        title: 'Budget near limit',
        body: 'Your ${budget.category} budget reached 80% for $period.',
      ),
      2 => (
        title: 'Budget limit reached',
        body: 'Your ${budget.category} budget reached its limit for $period.',
      ),
      _ => (
        title: 'Budget exceeded',
        body: 'Your ${budget.category} budget was exceeded for $period.',
      ),
    };

    try {
      _pending[key] = AppNotification(
        id: AppNotification.documentIdForKey(key),
        category: NotificationCategory.budget,
        eventType: event,
        title: copy.title,
        body: copy.body,
        createdAt: _now(),
        deduplicationKey: key,
        context: {'budgetId': budget.id, 'period': period},
      );
    } on FormatException {
      // Invalid budget identity cannot safely become a notification ID.
    }
  }

  Future<void> _flushPending() async {
    if (_pending.isEmpty) return;

    NotificationPreferences preferences;
    try {
      preferences = await _notificationService.getPreferences();
    } on Object {
      // Keep pending alerts so a later stream update can retry safely.
      return;
    }

    if (!preferences.budgetNotifications) {
      _pending.clear();
      return;
    }

    for (final entry in _pending.entries.toList(growable: false)) {
      try {
        await _notificationService.createIfAbsent(entry.value);
        _pending.remove(entry.key);
      } on Object {
        developer.log(
          'Budget notification write failed; will retry on a later update.',
          name: 'BudgetAlertEvaluator',
        );
      }
    }
  }

  int _rank(BudgetStatus status) => switch (status) {
    BudgetStatus.onTrack => 0,
    BudgetStatus.nearLimit => 1,
    BudgetStatus.limitReached => 2,
    BudgetStatus.exceeded => 3,
  };
}
