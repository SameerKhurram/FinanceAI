import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/app_notification.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/models/goal_contribution.dart';
import 'package:ai_finance_app/models/notification_preferences.dart';
import 'package:ai_finance_app/services/goal_reminder_evaluator.dart';
import 'package:ai_finance_app/services/notification_service.dart';
import 'package:ai_finance_app/screens/goals_screen.dart';

class _Notifications implements NotificationService {
  NotificationPreferences preferences = const NotificationPreferences();
  Object? preferenceError;
  Object? writeError;
  int createCalls = 0;
  final Map<String, AppNotification> stored = {};

  @override
  Future<NotificationPreferences> getPreferences() async {
    if (preferenceError case final error?) throw error;
    return preferences;
  }

  @override
  Future<bool> createIfAbsent(AppNotification notification) async {
    createCalls++;
    if (writeError case final error?) throw error;
    if (stored.containsKey(notification.deduplicationKey)) return false;
    stored[notification.deduplicationKey] = notification;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

FinancialGoal _goal({
  String id = 'goal-1',
  String name = 'Private goal name',
  DateTime? due,
  double target = 100,
  double saved = 0,
}) => FinancialGoal(
  id: id,
  name: name,
  targetAmount: target,
  initialSavedAmount: saved,
  targetDate: due ?? DateTime(2026, 12, 20),
);

GoalReminderEvaluator _evaluator(
  _Notifications notifications, {
  DateTime Function()? now,
}) => GoalReminderEvaluator(notificationService: notifications, now: now);

void main() {
  final today = DateTime(2026, 11, 20, 23, 40);

  test('more than 30 days remaining creates no reminder', () async {
    final notifications = _Notifications();
    await _evaluator(
      notifications,
      now: () => today,
    ).evaluate(_goal(due: DateTime(2026, 12, 21)));
    expect(notifications.stored, isEmpty);
  });

  test(
    'exactly 30 days and 8-30 day window use the 30-day milestone',
    () async {
      for (final days in [30, 25, 8]) {
        final notifications = _Notifications();
        await _evaluator(notifications, now: () => today).evaluate(
          _goal(due: DateTime(2026, 11, 20).add(Duration(days: days))),
        );
        expect(
          notifications.stored.values.single.body,
          'Your goal "Private goal name" is due in $days days.',
        );
        expect(notifications.stored.keys.single, contains(':30-day'));
      }
    },
  );

  test('exactly 7 days and 1-7 day window use the 7-day milestone', () async {
    for (final days in [7, 5, 1]) {
      final notifications = _Notifications();
      await _evaluator(
        notifications,
        now: () => today,
      ).evaluate(_goal(due: DateTime(2026, 11, 20).add(Duration(days: days))));
      expect(
        notifications.stored.values.single.body,
        'Your goal "Private goal name" is due in $days ${days == 1 ? 'day' : 'days'}.',
      );
      expect(notifications.stored.keys.single, contains(':7-day'));
    }
  });

  test(
    'due today uses the due-today milestone and local calendar date',
    () async {
      final notifications = _Notifications();
      await _evaluator(
        notifications,
        now: () => today,
      ).evaluate(_goal(due: DateTime(2026, 11, 20, 1)));
      expect(
        notifications.stored.values.single.body,
        'Your goal "Private goal name" is due today.',
      );
      expect(notifications.stored.keys.single, contains(':due-today'));
    },
  );

  test('empty goal names use a generic reminder message', () async {
    for (final name in ['', '   ']) {
      final notifications = _Notifications();
      await _evaluator(
        notifications,
        now: () => today,
      ).evaluate(_goal(name: name, due: DateTime(2026, 11, 27)));
      expect(
        notifications.stored.values.single.body,
        'Your savings goal is due in 7 days.',
      );
    }
  });

  test('long goal names remain within the notification body limit', () async {
    final notifications = _Notifications();
    await _evaluator(
      notifications,
      now: () => today,
    ).evaluate(_goal(name: 'Laptop😀' * 100, due: DateTime(2026, 11, 27)));
    final body = notifications.stored.values.single.body;
    expect(body, startsWith('Your goal "Laptop😀'));
    expect(body, endsWith('…" is due in 7 days.'));
    expect(body.length, lessThanOrEqualTo(500));
  });

  test('overdue and completed goals do not receive reminders', () async {
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => today);
    await evaluator.evaluate(_goal(due: DateTime(2026, 11, 19)));
    await evaluator.evaluate(_goal(saved: 100));
    expect(notifications.stored, isEmpty);
  });

  test('contributions that complete a goal suppress reminder', () async {
    final notifications = _Notifications();
    final goal = _goal(saved: 60).withContributionTotal(40);
    await _evaluator(notifications, now: () => today).evaluate(goal);
    expect(goal.statusAt(today), GoalStatus.completed);
    expect(notifications.stored, isEmpty);
  });

  test('invalid deadline data is rejected by the existing goal model', () {
    expect(
      () => FinancialGoal.fromMap('bad-goal', {
        'name': 'Goal',
        'targetDate': 'not-a-date',
      }),
      throwsFormatException,
    );
  });

  test('invalid goal values are ignored safely', () async {
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => today);
    await evaluator.evaluate(_goal(id: '', due: DateTime(2026, 11, 25)));
    await evaluator.evaluate(
      _goal(target: double.nan, due: DateTime(2026, 11, 25)),
    );
    expect(notifications.stored, isEmpty);
  });

  test('initial evaluation creates only the current milestone', () async {
    final notifications = _Notifications();
    await _evaluator(
      notifications,
      now: () => today,
    ).evaluate(_goal(due: DateTime(2026, 11, 25)));
    expect(notifications.stored, hasLength(1));
    expect(notifications.stored.keys.single, contains(':7-day'));
  });

  test('goal moving into later windows creates each milestone once', () async {
    var now = DateTime(2026, 11, 1);
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => now);
    final deadline = DateTime(2026, 12, 1);
    await evaluator.evaluate(_goal(due: deadline)); // 30 days.
    now = DateTime(2026, 11, 24);
    await evaluator.evaluate(_goal(due: deadline)); // 7 days.
    now = DateTime(2026, 12, 1);
    await evaluator.evaluate(_goal(due: deadline)); // Today.
    expect(notifications.stored.keys, hasLength(3));
    expect(
      notifications.stored.keys,
      contains('goal:goal-1:2026-12-01:30-day'),
    );
    expect(notifications.stored.keys, contains('goal:goal-1:2026-12-01:7-day'));
    expect(
      notifications.stored.keys,
      contains('goal:goal-1:2026-12-01:due-today'),
    );
  });

  test(
    'repeated snapshots and screen reopening remain duplicate-safe',
    () async {
      final notifications = _Notifications();
      final goal = _goal(due: DateTime(2026, 11, 25));
      await _evaluator(notifications, now: () => today).evaluate(goal);
      await _evaluator(notifications, now: () => today).evaluate(goal);
      expect(notifications.stored, hasLength(1));
    },
  );

  test(
    'app restart at a later window skips missed earlier milestones',
    () async {
      final notifications = _Notifications();
      await _evaluator(
        notifications,
        now: () => today,
      ).evaluate(_goal(due: DateTime(2026, 11, 25)));
      expect(notifications.stored.keys.single, contains(':7-day'));
      expect(notifications.stored, hasLength(1));
    },
  );

  test('deadline edit creates a new schedule identity', () async {
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => today);
    await evaluator.evaluate(_goal(due: DateTime(2026, 11, 25)));
    await evaluator.evaluate(_goal(due: DateTime(2026, 11, 26)));
    expect(notifications.stored, hasLength(2));
    expect(notifications.stored.keys, contains('goal:goal-1:2026-11-25:7-day'));
    expect(notifications.stored.keys, contains('goal:goal-1:2026-11-26:7-day'));
  });

  test('disabled goal preference suppresses reminders', () async {
    final notifications = _Notifications()
      ..preferences = const NotificationPreferences(goalReminders: false);
    await _evaluator(
      notifications,
      now: () => today,
    ).evaluate(_goal(due: DateTime(2026, 11, 25)));
    expect(notifications.stored, isEmpty);
  });

  test(
    'missing authentication is handled without creating a reminder',
    () async {
      final notifications = _Notifications()
        ..preferenceError = const NotificationServiceException(
          'Please sign in to access notifications.',
        );
      await expectLater(
        _evaluator(
          notifications,
          now: () => today,
        ).evaluate(_goal(due: DateTime(2026, 11, 25))),
        completes,
      );
      expect(notifications.stored, isEmpty);
    },
  );

  test(
    'notification write failure is contained and can retry on reevaluation',
    () async {
      final notifications = _Notifications()
        ..writeError = StateError('offline');
      final evaluator = _evaluator(notifications, now: () => today);
      final goal = _goal(due: DateTime(2026, 11, 25));
      await expectLater(evaluator.evaluate(goal), completes);
      expect(notifications.stored, isEmpty);
      notifications.writeError = null;
      await evaluator.evaluate(goal);
      expect(notifications.stored, hasLength(1));
    },
  );

  test('multiple goals receive independent reminders', () async {
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => today);
    await evaluator.evaluate(_goal(id: 'goal-a', due: DateTime(2026, 11, 25)));
    await evaluator.evaluate(_goal(id: 'goal-b', due: DateTime(2026, 11, 25)));
    expect(notifications.stored, hasLength(2));
  });

  test('goal completion and progress calculations remain unchanged', () {
    final goal = _goal(saved: 20).withContributionTotal(30);
    expect(goal.currentSaved, 50);
    expect(goal.progress, 0.5);
    expect(goal.remainingAmount, 50);
    expect(goal.statusAt(today), GoalStatus.active);
  });

  testWidgets('contribution stream completion prevents reminder creation', (
    tester,
  ) async {
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => today);
    await tester.pumpWidget(
      MaterialApp(
        home: GoalsScreen(
          goalsStream: Stream.value([_goal(due: DateTime(2026, 11, 25))]),
          contributionsForGoal: (_) => Stream.value([
            GoalContribution(
              id: 'contribution-1',
              amount: 100,
              contributedAt: today,
            ),
          ]),
          initialDate: today,
          goalReminderEvaluator: evaluator,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Completed'), findsOneWidget);
    expect(notifications.stored, isEmpty);
  });

  testWidgets('app resume re-evaluates cached goal for the current date', (
    tester,
  ) async {
    var current = DateTime(2026, 10, 30);
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => current);
    final deadline = DateTime(2026, 12, 1);
    await tester.pumpWidget(
      MaterialApp(
        home: GoalsScreen(
          goalsStream: Stream.value([_goal(due: deadline)]),
          contributionsForGoal: (_) => Stream.value(const <GoalContribution>[]),
          initialDate: current,
          goalReminderEvaluator: evaluator,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(notifications.stored, isEmpty);

    current = DateTime(2026, 11, 24);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(notifications.stored.keys, contains('goal:goal-1:2026-12-01:7-day'));
  });
}
