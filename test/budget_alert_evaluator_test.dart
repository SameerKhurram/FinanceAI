import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:ai_finance_app/models/app_notification.dart';
import 'package:ai_finance_app/models/category_budget.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/notification_preferences.dart';
import 'package:ai_finance_app/services/budget_alert_evaluator.dart';
import 'package:ai_finance_app/services/notification_service.dart';
import 'package:ai_finance_app/screens/budget_screen.dart';
import 'package:ai_finance_app/utils/budget_calculator.dart';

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

CategoryBudget _budget({
  String id = '2026_11_Food',
  String category = 'Food',
  int month = 11,
  int year = 2026,
  double limit = 10000,
}) => CategoryBudget(
  id: id,
  category: category,
  limit: limit,
  month: month,
  year: year,
);

BudgetProgress _progress(double spent, {CategoryBudget? budget}) =>
    BudgetProgress(budget: budget ?? _budget(), spent: spent);

BudgetAlertEvaluator _evaluator(
  _Notifications notifications, {
  DateTime Function()? now,
}) => BudgetAlertEvaluator(notificationService: notifications, now: now);

void main() {
  final now = DateTime(2026, 11, 22);

  test('spending below 80 percent creates no notification', () async {
    final notifications = _Notifications();
    await _evaluator(notifications, now: () => now).evaluate([_progress(7999)]);
    expect(notifications.stored, isEmpty);
  });

  test(
    'exactly 80 percent and between 80 and 100 create near-limit only',
    () async {
      for (final spent in [8000.0, 9500.0]) {
        final notifications = _Notifications();
        await _evaluator(
          notifications,
          now: () => now,
        ).evaluate([_progress(spent)]);
        expect(
          notifications.stored.values.single.eventType,
          NotificationEventType.budget80,
        );
      }
    },
  );

  test('exactly 100 percent creates limit-reached alert', () async {
    final notifications = _Notifications();
    await _evaluator(
      notifications,
      now: () => now,
    ).evaluate([_progress(10000)]);
    expect(
      notifications.stored.values.single.eventType,
      NotificationEventType.budget100,
    );
  });

  test('above 100 percent creates exceeded alert', () async {
    final notifications = _Notifications();
    await _evaluator(
      notifications,
      now: () => now,
    ).evaluate([_progress(11000)]);
    expect(
      notifications.stored.values.single.eventType,
      NotificationEventType.budgetExceeded,
    );
  });

  test('existing calculator money tolerance is preserved', () async {
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => now);
    await evaluator.evaluate([_progress(10000.005)]);
    expect(
      notifications.stored.values.single.eventType,
      NotificationEventType.budget100,
    );

    final next = _Notifications();
    await _evaluator(next, now: () => now).evaluate([_progress(10000.02)]);
    expect(
      next.stored.values.single.eventType,
      NotificationEventType.budgetExceeded,
    );
  });

  test(
    'initial evaluation above a threshold emits only the highest status',
    () async {
      for (final (spent, expected) in [
        (8500.0, NotificationEventType.budget80),
        (10000.0, NotificationEventType.budget100),
        (11000.0, NotificationEventType.budgetExceeded),
      ]) {
        final notifications = _Notifications();
        await _evaluator(
          notifications,
          now: () => now,
        ).evaluate([_progress(spent)]);
        expect(notifications.stored.values, hasLength(1));
        expect(notifications.stored.values.single.eventType, expected);
      }
    },
  );

  test('later evaluations emit newly crossed thresholds only', () async {
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => now);
    await evaluator.evaluate([_progress(7000)]);
    await evaluator.evaluate([_progress(8500)]);
    await evaluator.evaluate([_progress(10000)]);
    await evaluator.evaluate([_progress(11000)]);
    expect(notifications.stored.values.map((item) => item.eventType).toSet(), {
      NotificationEventType.budget80,
      NotificationEventType.budget100,
      NotificationEventType.budgetExceeded,
    });
    expect(notifications.stored, hasLength(3));
  });

  test(
    'jump across multiple thresholds emits each crossed threshold',
    () async {
      final notifications = _Notifications();
      final evaluator = _evaluator(notifications, now: () => now);
      await evaluator.evaluate([_progress(7000)]);
      await evaluator.evaluate([_progress(11000)]);
      expect(notifications.stored.values, hasLength(3));
    },
  );

  test(
    'repeated snapshots and screen reopening do not duplicate alerts',
    () async {
      final notifications = _Notifications();
      await _evaluator(
        notifications,
        now: () => now,
      ).evaluate([_progress(8500)]);
      await _evaluator(
        notifications,
        now: () => now,
      ).evaluate([_progress(8500)]);
      expect(notifications.stored, hasLength(1));
      expect(notifications.createCalls, 2);
    },
  );

  test('month rollover uses the new period and ignores old periods', () async {
    var current = DateTime(2026, 10, 31);
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => current);
    await evaluator.evaluate([
      _progress(9000, budget: _budget(month: 10, id: '2026_10_Food')),
    ]);
    current = DateTime(2026, 11, 1);
    await evaluator.evaluate([
      _progress(9000, budget: _budget(month: 10, id: '2026_10_Food')),
      _progress(9000, budget: _budget(month: 11, id: '2026_11_Food')),
    ]);
    expect(notifications.stored, hasLength(2));
    expect(
      notifications.stored.keys,
      contains('budget:2026_10_Food:2026-10:80'),
    );
    expect(
      notifications.stored.keys,
      contains('budget:2026_11_Food:2026-11:80'),
    );
  });

  test('budget categories have independent notification identities', () async {
    final notifications = _Notifications();
    await _evaluator(notifications, now: () => now).evaluate([
      _progress(8500, budget: _budget()),
      _progress(
        8500,
        budget: _budget(id: '2026_11_Travel', category: 'Travel'),
      ),
    ]);
    expect(notifications.stored, hasLength(2));
  });

  test('disabled budget preference suppresses alerts', () async {
    final notifications = _Notifications()
      ..preferences = const NotificationPreferences(budgetNotifications: false);
    await _evaluator(notifications, now: () => now).evaluate([_progress(8500)]);
    expect(notifications.stored, isEmpty);
  });

  test(
    'missing authentication is handled without an alert or exception',
    () async {
      final notifications = _Notifications()
        ..preferenceError = const NotificationServiceException(
          'Please sign in to access notifications.',
        );
      await expectLater(
        _evaluator(notifications, now: () => now).evaluate([_progress(8500)]),
        completes,
      );
      expect(notifications.stored, isEmpty);
    },
  );

  test('invalid budget data is ignored safely', () async {
    final notifications = _Notifications();
    await _evaluator(notifications, now: () => now).evaluate([
      _progress(8500, budget: _budget(id: '')),
      _progress(8500, budget: _budget(limit: 0)),
      _progress(double.nan),
      _progress(8500, budget: _budget(month: 12, id: '2026_12_Food')),
    ]);
    expect(notifications.stored, isEmpty);
  });

  test('notification write failure is retried on a later update', () async {
    final notifications = _Notifications()..writeError = StateError('offline');
    final evaluator = _evaluator(notifications, now: () => now);
    await expectLater(evaluator.evaluate([_progress(8500)]), completes);
    expect(notifications.stored, isEmpty);
    notifications.writeError = null;
    await evaluator.evaluate([_progress(8500)]);
    expect(notifications.stored, hasLength(1));
  });

  test('alerts use budget status returned by BudgetCalculator', () async {
    expect(BudgetCalculator.status(8000, 10000), BudgetStatus.nearLimit);
    expect(BudgetCalculator.status(10000, 10000), BudgetStatus.limitReached);
    expect(BudgetCalculator.status(10000.02, 10000), BudgetStatus.exceeded);
  });

  testWidgets('BudgetScreen evaluates alerts when streams provide their data', (
    tester,
  ) async {
    final notifications = _Notifications();
    final evaluator = _evaluator(notifications, now: () => now);
    await tester.pumpWidget(
      MaterialApp(
        home: BudgetScreen(
          initialMonth: now,
          budgetAlertEvaluator: evaluator,
          budgetsStream: Stream.value([_budget()]),
          transactionsStream: Stream.value([
            FinanceTransaction(
              id: 'synthetic-expense',
              amount: 8500,
              description: 'Synthetic expense',
              category: 'Food',
              date: now,
              type: TransactionType.expense,
            ),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      notifications.stored.values.single.eventType,
      NotificationEventType.budget80,
    );
  });
}
