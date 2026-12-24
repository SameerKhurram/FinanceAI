import 'dart:developer' as developer;

import '../models/app_notification.dart';
import '../models/financial_goal.dart';
import '../utils/goal_reminder.dart';
import 'notification_service.dart';

class GoalReminderEvaluator {
  GoalReminderEvaluator({
    required NotificationService notificationService,
    DateTime Function()? now,
  }) : _notificationService = notificationService,
       _now = now ?? DateTime.now;

  final NotificationService _notificationService;
  final DateTime Function() _now;

  /// Creates only the reminder for the goal's current deadline window.
  /// Stable keys make repeated evaluations and app restarts idempotent.
  Future<void> evaluate(FinancialGoal goal) async {
    try {
      if (goal.id.trim().isEmpty ||
          !goal.targetAmount.isFinite ||
          goal.targetAmount <= 0 ||
          !goal.currentSaved.isFinite ||
          goal.currentSaved < 0) {
        return;
      }

      final now = _now();
      final days = GoalReminder.daysRemaining(goal, now);
      if (days == null || days < 0) return;

      final milestone = switch (days) {
        0 => 'due-today',
        <= 7 => '7-day',
        _ => '30-day',
      };
      final deadline = _dateKey(goal.targetDate);
      final key = 'goal:${goal.id}:$deadline:$milestone';
      final timing = switch (milestone) {
        'due-today' => 'is due today.',
        '7-day' => 'is due in $days ${days == 1 ? 'day' : 'days'}.',
        _ => 'is due in $days days.',
      };
      final body = _reminderBody(goal.name, timing);
      final copy = switch (milestone) {
        'due-today' => (title: 'Savings goal due today', body: body),
        '7-day' => (title: 'Savings goal reminder', body: body),
        _ => (title: 'Savings goal reminder', body: body),
      };

      final preferences = await _notificationService.getPreferences();
      if (!preferences.goalReminders) return;

      await _notificationService.createIfAbsent(
        AppNotification(
          id: AppNotification.documentIdForKey(key),
          category: NotificationCategory.goal,
          eventType: NotificationEventType.goalDue,
          title: copy.title,
          body: copy.body,
          createdAt: now,
          deduplicationKey: key,
          context: {'goalId': goal.id, 'period': deadline},
        ),
      );
    } on Object {
      // Reminders are secondary to goal and contribution operations.
      developer.log(
        'Goal reminder evaluation failed.',
        name: 'GoalReminderEvaluator',
      );
    }
  }

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String _reminderBody(String rawName, String timing) {
    final name = rawName.trim();
    if (name.isEmpty) return 'Your savings goal $timing';

    const prefix = 'Your goal "';
    const closing = '" ';
    final nameLimit = 500 - prefix.length - closing.length - timing.length;
    final displayName = _truncateByCodeUnits(name, nameLimit);
    return '$prefix$displayName$closing$timing';
  }

  String _truncateByCodeUnits(String value, int limit) {
    if (value.length <= limit) return value;

    final kept = StringBuffer();
    var codeUnits = 0;
    for (final rune in value.runes) {
      final runeLength = rune > 0xFFFF ? 2 : 1;
      if (codeUnits + runeLength > limit - 1) break;
      kept.writeCharCode(rune);
      codeUnits += runeLength;
    }
    return '$kept…';
  }
}
