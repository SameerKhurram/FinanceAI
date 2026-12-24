// These Firebase interfaces are sealed; lightweight fakes keep tests offline.
// ignore_for_file: subtype_of_sealed_class

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/app_notification.dart';
import 'package:ai_finance_app/models/notification_preferences.dart';
import 'package:ai_finance_app/screens/alerts_screen.dart';
import 'package:ai_finance_app/screens/notification_settings_screen.dart';
import 'package:ai_finance_app/services/notification_service.dart';
import 'package:ai_finance_app/widgets/home_notification_button.dart';

class _User extends Fake implements User {
  _User(this.uid);
  @override
  final String uid;
}

class _Auth extends Fake implements FirebaseAuth {
  _Auth(this.user) : changes = StreamController<User?>.broadcast();
  User? user;
  final StreamController<User?> changes;
  @override
  User? get currentUser => user;
  @override
  Stream<User?> authStateChanges() => changes.stream;
}

class _Notifications implements NotificationService {
  _Notifications(this.auth);
  final _Auth auth;
  final Map<String, List<AppNotification>> byUser = {};
  final Map<String, List<StreamController<List<AppNotification>>>> streams = {};
  final List<String> markedRead = [];
  final List<NotificationPreferences> savedPreferences = [];
  NotificationPreferences preferences = const NotificationPreferences();
  Object? readError;
  Object? saveError;
  Object? markError;
  bool autoEmit = true;

  @override
  Stream<List<AppNotification>> watchNotifications() {
    final uid = auth.currentUser?.uid ?? '';
    late final StreamController<List<AppNotification>> controller;
    controller = StreamController<List<AppNotification>>.broadcast(
      onListen: () => scheduleMicrotask(() {
        if (!autoEmit) return;
        if (!controller.isClosed) controller.add(_sorted(uid));
      }),
    );
    streams.putIfAbsent(uid, () => []).add(controller);
    return controller.stream;
  }

  List<AppNotification> _sorted(String uid) =>
      [...(byUser[uid] ?? const [])]
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  void _emit(String uid) {
    for (final stream in streams[uid] ?? const []) {
      if (!stream.isClosed) stream.add(_sorted(uid));
    }
  }

  @override
  Future<void> markAsRead(String notificationId) async {
    if (markError case final error?) throw error;
    final uid = auth.currentUser!.uid;
    markedRead.add(notificationId);
    byUser[uid] = _sorted(uid)
        .map(
          (notification) => notification.id == notificationId
              ? notification.copyWith(readAt: DateTime.now())
              : notification,
        )
        .toList();
    _emit(uid);
  }

  @override
  Future<NotificationPreferences> getPreferences() async {
    if (readError case final error?) throw error;
    return preferences;
  }

  @override
  Future<void> updatePreferences(NotificationPreferences value) async {
    if (saveError case final error?) throw error;
    preferences = value;
    savedPreferences.add(value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppNotification _notice(String id, DateTime createdAt, {DateTime? readAt}) =>
    AppNotification(
      id: id,
      category: NotificationCategory.expense,
      eventType: NotificationEventType.expenseRecorded,
      title: 'Expense recorded',
      body: 'A new expense was recorded successfully.',
      createdAt: createdAt,
      readAt: readAt,
      deduplicationKey: 'expense:$id',
    );

void main() {
  late _Auth auth;
  late _Notifications notifications;

  Future<void> pumpAlerts(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AlertsScreen(
          firebaseAuth: auth,
          notificationService: notifications,
        ),
      ),
    );
    await tester.pump();
  }

  setUp(() {
    auth = _Auth(_User('user-a'));
    notifications = _Notifications(auth);
  });

  tearDown(() async {
    await auth.changes.close();
    for (final streams in notifications.streams.values) {
      for (final stream in streams) {
        await stream.close();
      }
    }
  });

  testWidgets('shows loading, empty, and error states with retry', (
    tester,
  ) async {
    notifications.autoEmit = false;
    await pumpAlerts(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final controller = notifications.streams['user-a']!.last;
    controller.add(const []);
    await tester.pump();
    expect(find.text('No alerts yet'), findsOneWidget);
    controller.addError(StateError('offline'));
    await tester.pump();
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('renders newest first and distinguishes read from unread', (
    tester,
  ) async {
    notifications.byUser['user-a'] = [
      _notice('old', DateTime(2026, 1, 1), readAt: DateTime(2026, 1, 2)),
      _notice('new', DateTime(2026, 2, 1)),
    ];
    await pumpAlerts(tester);
    await tester.pump();
    final newTitle = tester.getTopLeft(find.text('Expense recorded').first).dy;
    final oldTitle = tester.getTopLeft(find.text('Expense recorded').last).dy;
    expect(newTitle, lessThan(oldTitle));
    expect(find.text('Tap to mark as read'), findsOneWidget);
    expect(find.byKey(const ValueKey('notification-new')), findsOneWidget);
    expect(find.byKey(const ValueKey('notification-old')), findsOneWidget);
  });

  testWidgets('marks an unread notification as read from Firestore service', (
    tester,
  ) async {
    notifications.byUser['user-a'] = [_notice('unread', DateTime(2026, 2, 1))];
    await pumpAlerts(tester);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('notification-unread')));
    await tester.pump();
    expect(notifications.markedRead, ['unread']);
    expect(find.text('Tap to mark as read'), findsNothing);
  });

  testWidgets('does not claim read status when update fails', (tester) async {
    notifications.markError = StateError('offline');
    notifications.byUser['user-a'] = [_notice('unread', DateTime(2026, 2, 1))];
    await pumpAlerts(tester);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('notification-unread')));
    await tester.pump();
    expect(find.text('Tap to mark as read'), findsOneWidget);
    expect(
      find.text('Unable to update this alert. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('rebinds notifications when authenticated user changes', (
    tester,
  ) async {
    notifications.byUser['user-a'] = [
      _notice('private-a', DateTime(2026, 2, 1)),
    ];
    notifications.byUser['user-b'] = [
      _notice('private-b', DateTime(2026, 2, 2)),
    ];
    await pumpAlerts(tester);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('notification-private-a')),
      findsOneWidget,
    );
    auth.user = _User('user-b');
    auth.changes.add(auth.user);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('notification-private-b')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('notification-private-a')), findsNothing);
  });

  testWidgets('preference switches default enabled and preserve other values', (
    tester,
  ) async {
    notifications.preferences = const NotificationPreferences(
      expenseNotifications: false,
      budgetNotifications: true,
      goalReminders: false,
      unusualSpendingAlerts: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NotificationSettingsScreen(
          firebaseAuth: auth,
          notificationService: notifications,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Switch), findsNWidgets(4));
    final goalSwitch = find.descendant(
      of: find.ancestor(
        of: find.text('Savings goal reminders'),
        matching: find.byType(SwitchListTile),
      ),
      matching: find.byType(Switch),
    );
    await tester.tap(goalSwitch);
    await tester.pumpAndSettle();
    expect(notifications.preferences.goalReminders, isTrue);
    expect(notifications.preferences.expenseNotifications, isFalse);
    expect(notifications.preferences.budgetNotifications, isTrue);
    expect(notifications.preferences.unusualSpendingAlerts, isTrue);
    expect(notifications.savedPreferences, hasLength(1));
  });

  testWidgets(
    'successful preference OFF and ON saves show success and persist after reopening',
    (tester) async {
      Future<void> openSettings() async {
        await tester.pumpWidget(
          MaterialApp(
            home: NotificationSettingsScreen(
              firebaseAuth: auth,
              notificationService: notifications,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Finder expenseSwitch() => find.descendant(
        of: find.ancestor(
          of: find.text('Expense notifications'),
          matching: find.byType(SwitchListTile),
        ),
        matching: find.byType(Switch),
      );

      await openSettings();
      await tester.tap(expenseSwitch());
      await tester.pumpAndSettle();
      expect(notifications.preferences.expenseNotifications, isFalse);
      expect(notifications.savedPreferences, hasLength(1));
      expect(tester.widget<Switch>(expenseSwitch()).value, isFalse);
      expect(find.text('Notification settings saved.'), findsOneWidget);
      expect(
        find.text('Could not save notification settings. Please try again.'),
        findsNothing,
      );

      ScaffoldMessenger.of(
        tester.element(find.byType(NotificationSettingsScreen)),
      ).hideCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.tap(expenseSwitch());
      await tester.pumpAndSettle();
      expect(notifications.preferences.expenseNotifications, isTrue);
      expect(notifications.savedPreferences, hasLength(2));
      expect(tester.widget<Switch>(expenseSwitch()).value, isTrue);
      expect(
        find.text('Could not save notification settings. Please try again.'),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await openSettings();
      expect(notifications.preferences.expenseNotifications, isTrue);
      expect(tester.widget<Switch>(expenseSwitch()).value, isTrue);
    },
  );

  testWidgets('preference save failure keeps the stored setting state', (
    tester,
  ) async {
    notifications.saveError = StateError('offline');
    await tester.pumpWidget(
      MaterialApp(
        home: NotificationSettingsScreen(
          firebaseAuth: auth,
          notificationService: notifications,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final expenseSwitch = find.descendant(
      of: find.ancestor(
        of: find.text('Expense notifications'),
        matching: find.byType(SwitchListTile),
      ),
      matching: find.byType(Switch),
    );
    await tester.tap(expenseSwitch);
    await tester.pumpAndSettle();
    expect(notifications.preferences.expenseNotifications, isTrue);
    expect(notifications.savedPreferences, isEmpty);
    expect(tester.widget<Switch>(expenseSwitch).value, isTrue);
    expect(
      find.text('Could not save notification settings. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('all preferences default enabled when no settings exist', (
    tester,
  ) async {
    notifications.preferences = const NotificationPreferences();
    await tester.pumpWidget(
      MaterialApp(
        home: NotificationSettingsScreen(
          firebaseAuth: auth,
          notificationService: notifications,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final switches = tester.widgetList<Switch>(find.byType(Switch));
    expect(switches, hasLength(4));
    expect(switches.every((switchWidget) => switchWidget.value), isTrue);
  });

  testWidgets('each preference can be saved independently', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NotificationSettingsScreen(
          firebaseAuth: auth,
          notificationService: notifications,
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> toggle(String title) async {
      final control = find.descendant(
        of: find.ancestor(
          of: find.text(title),
          matching: find.byType(SwitchListTile),
        ),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await toggle('Expense notifications');
    expect(notifications.preferences.expenseNotifications, isFalse);
    await toggle('Budget notifications');
    expect(notifications.preferences.budgetNotifications, isFalse);
    await toggle('Savings goal reminders');
    expect(notifications.preferences.goalReminders, isFalse);
    await toggle('Unusual-spending alerts');
    expect(notifications.preferences.unusualSpendingAlerts, isFalse);
    expect(notifications.savedPreferences, hasLength(4));
  });

  testWidgets('home alerts button shows unread count and invokes navigation', (
    tester,
  ) async {
    notifications.byUser['user-a'] = [
      _notice('unread-1', DateTime(2026, 2, 2)),
      _notice('read', DateTime(2026, 2, 1), readAt: DateTime(2026, 2, 3)),
      _notice('unread-2', DateTime(2026, 1, 30)),
    ];
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeNotificationButton(
            firebaseAuth: auth,
            notificationService: notifications,
            onPressed: () => tapped = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byTooltip('2 unread alerts'));
    expect(tapped, isTrue);
  });
}
