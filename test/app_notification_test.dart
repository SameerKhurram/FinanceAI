import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/app_notification.dart';

AppNotification _notification() => AppNotification(
  id: 'expense%3Aabc',
  category: NotificationCategory.expense,
  eventType: NotificationEventType.expenseRecorded,
  title: 'Expense recorded',
  body: 'A new expense was recorded.',
  createdAt: DateTime.utc(2026, 11, 21),
  deduplicationKey: 'expense:abc',
  context: const {'transactionId': 'abc'},
);

void main() {
  test('notification serializes and deserializes supported fields', () {
    final notification = _notification();
    final stored = notification.toMap();
    final restored = AppNotification.fromMap(notification.id, stored);
    expect(stored['category'], 'expense');
    expect(stored['eventType'], 'expense_recorded');
    expect(stored['createdAt'], isA<Timestamp>());
    expect(restored.id, notification.id);
    expect(restored.category, NotificationCategory.expense);
    expect(restored.eventType, NotificationEventType.expenseRecorded);
    expect(restored.context, {'transactionId': 'abc'});
    expect(restored.readAt, isNull);
  });

  test(
    'notification rejects invalid event, mismatched category, and excess context',
    () {
      final map = _notification().toMap();
      expect(
        () => AppNotification.fromMap('id', {...map, 'eventType': 'unknown'}),
        throwsFormatException,
      );
      expect(
        () => AppNotification(
          id: 'id',
          category: NotificationCategory.goal,
          eventType: NotificationEventType.expenseRecorded,
          title: 'Title',
          body: 'Body',
          createdAt: DateTime.utc(2026),
          deduplicationKey: 'key',
        ),
        throwsFormatException,
      );
      expect(
        () => AppNotification.fromMap('id', {...map, 'createdAt': 'bad'}),
        throwsFormatException,
      );
      expect(
        () => AppNotification.fromMap('different-id', map),
        throwsFormatException,
      );
      expect(
        () => AppNotification(
          id: 'id',
          category: NotificationCategory.expense,
          eventType: NotificationEventType.expenseRecorded,
          title: 'Title',
          body: 'Body',
          createdAt: DateTime.utc(2026),
          deduplicationKey: 'key',
          context: const {'description': 'private detail'},
        ),
        throwsFormatException,
      );
    },
  );

  test('document ID is deterministic and slash-safe', () {
    expect(
      AppNotification.documentIdForKey('budget/food/2026-11'),
      'budget%2Ffood%2F2026-11',
    );
    expect(() => AppNotification.documentIdForKey(''), throwsFormatException);
  });
}
