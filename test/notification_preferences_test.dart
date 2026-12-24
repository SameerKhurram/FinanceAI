import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/notification_preferences.dart';

void main() {
  test('all notification preferences default to enabled', () {
    final preferences = NotificationPreferences.fromMap(null);
    expect(preferences.expenseNotifications, isTrue);
    expect(preferences.budgetNotifications, isTrue);
    expect(preferences.goalReminders, isTrue);
    expect(preferences.unusualSpendingAlerts, isTrue);
  });

  test(
    'missing fields default to enabled and populated fields are preserved',
    () {
      final preferences = NotificationPreferences.fromMap({
        'budgetNotifications': false,
      });
      expect(preferences.expenseNotifications, isTrue);
      expect(preferences.budgetNotifications, isFalse);
      expect(preferences.goalReminders, isTrue);
      expect(preferences.unusualSpendingAlerts, isTrue);
      expect(
        NotificationPreferences.fromMap(
          preferences.toMap(),
        ).budgetNotifications,
        isFalse,
      );
    },
  );

  test('invalid preference field type is rejected', () {
    expect(
      () => NotificationPreferences.fromMap({'goalReminders': 'false'}),
      throwsFormatException,
    );
  });
}
