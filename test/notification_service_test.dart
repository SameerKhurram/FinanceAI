// These Firestore interfaces are sealed; lightweight fakes keep tests offline.
// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/app_notification.dart';
import 'package:ai_finance_app/models/notification_preferences.dart';
import 'package:ai_finance_app/services/notification_service.dart';

class _TestUser extends Fake implements User {
  _TestUser(this.uid);
  @override
  final String uid;
}

class _TestAuth extends Fake implements FirebaseAuth {
  _TestAuth(this.currentUser);
  @override
  final User? currentUser;
}

class _MemoryFirestore extends Fake implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> documents = {};
  final List<String> requestedPaths = [];
  FirebaseException? failure;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _MemoryCollection(path, this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    if (failure != null) throw failure!;
    return transactionHandler(_MemoryTransaction(this));
  }
}

class _MemoryCollection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _MemoryCollection(this.path, this.firestore);
  @override
  final String path;
  @override
  final _MemoryFirestore firestore;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? id]) {
    final documentId = id ?? 'generated';
    final fullPath = '$path/$documentId';
    firestore.requestedPaths.add(fullPath);
    return _MemoryDocument(fullPath, firestore);
  }
}

class _MemoryDocument extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _MemoryDocument(this.path, this.firestore);
  @override
  final String path;
  @override
  final _MemoryFirestore firestore;
  @override
  String get id => path.split('/').last;

  @override
  CollectionReference<Map<String, dynamic>> collection(String subcollection) =>
      _MemoryCollection('$path/$subcollection', firestore);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async => _MemorySnapshot(id, firestore.documents[path]);

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    if (firestore.failure != null) throw firestore.failure!;
    firestore.documents[path] = Map<String, dynamic>.from(data);
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    final existing = firestore.documents[path];
    if (existing == null) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'not-found');
    }
    for (final entry in data.entries) {
      existing[entry.key as String] = entry.value;
    }
  }
}

class _MemorySnapshot extends Fake
    implements DocumentSnapshot<Map<String, dynamic>> {
  _MemorySnapshot(this.id, this._data);
  @override
  final String id;
  final Map<String, dynamic>? _data;
  @override
  bool get exists => _data != null;
  @override
  Map<String, dynamic>? data() => _data;
}

class _MemoryTransaction extends Fake implements Transaction {
  _MemoryTransaction(this.firestore);
  final _MemoryFirestore firestore;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async =>
      _MemorySnapshot(
            documentReference.id,
            firestore.documents[documentReference.path],
          )
          as DocumentSnapshot<T>;

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    firestore.documents[documentReference.path] = Map<String, dynamic>.from(
      data as Map<String, dynamic>,
    );
    return this;
  }
}

AppNotification _notification(String key) => AppNotification(
  id: AppNotification.documentIdForKey(key),
  category: NotificationCategory.expense,
  eventType: NotificationEventType.expenseRecorded,
  title: 'Expense recorded',
  body: 'A new expense was recorded.',
  createdAt: DateTime.utc(2026, 11, 21),
  deduplicationKey: key,
);

void main() {
  test('signed-out calls fail before accessing Firestore', () async {
    final firestore = _MemoryFirestore();
    final service = NotificationService(
      firestore: firestore,
      firebaseAuth: _TestAuth(null),
    );
    await expectLater(
      service.watchNotifications(),
      emitsError(isA<NotificationServiceException>()),
    );
    await expectLater(
      service.getPreferences(),
      throwsA(isA<NotificationServiceException>()),
    );
    await expectLater(
      service.updatePreferences(const NotificationPreferences()),
      throwsA(isA<NotificationServiceException>()),
    );
    await expectLater(
      service.markAsRead('notification'),
      throwsA(isA<NotificationServiceException>()),
    );
    await expectLater(
      service.createIfAbsent(_notification('expense:1')),
      throwsA(isA<NotificationServiceException>()),
    );
    expect(firestore.requestedPaths, isEmpty);
  });

  test('notifications are scoped to the authenticated user', () async {
    final firestore = _MemoryFirestore();
    final service = NotificationService(
      firestore: firestore,
      firebaseAuth: _TestAuth(_TestUser('user-a')),
    );
    await service.createIfAbsent(_notification('expense:1'));
    expect(
      firestore.requestedPaths,
      contains('users/user-a/notifications/expense%3A1'),
    );
    expect(firestore.documents.keys, everyElement(startsWith('users/user-a/')));
  });

  test('create-if-absent prevents duplicate notification records', () async {
    final firestore = _MemoryFirestore();
    final service = NotificationService(
      firestore: firestore,
      firebaseAuth: _TestAuth(_TestUser('user-a')),
    );
    expect(await service.createIfAbsent(_notification('expense:1')), isTrue);
    expect(await service.createIfAbsent(_notification('expense:1')), isFalse);
    expect(firestore.documents, hasLength(1));
  });

  test('the same notification key is isolated between users', () async {
    final firestore = _MemoryFirestore();
    final first = NotificationService(
      firestore: firestore,
      firebaseAuth: _TestAuth(_TestUser('user-a')),
    );
    final second = NotificationService(
      firestore: firestore,
      firebaseAuth: _TestAuth(_TestUser('user-b')),
    );
    await first.createIfAbsent(_notification('expense:shared-key'));
    await second.createIfAbsent(_notification('expense:shared-key'));
    expect(
      firestore.documents.keys,
      contains('users/user-a/notifications/expense%3Ashared-key'),
    );
    expect(
      firestore.documents.keys,
      contains('users/user-b/notifications/expense%3Ashared-key'),
    );
    expect(firestore.documents, hasLength(2));
  });

  test(
    'mark-as-read updates only the current user notification readAt',
    () async {
      final firestore = _MemoryFirestore();
      final service = NotificationService(
        firestore: firestore,
        firebaseAuth: _TestAuth(_TestUser('user-a')),
      );
      await service.createIfAbsent(_notification('expense:1'));
      await service.markAsRead('expense%3A1');
      final stored =
          firestore.documents['users/user-a/notifications/expense%3A1']!;
      expect(stored['readAt'], isA<FieldValue>());
      expect(stored['eventType'], 'expense_recorded');
    },
  );

  test(
    'preferences default when absent and update at user-scoped path',
    () async {
      final firestore = _MemoryFirestore();
      final service = NotificationService(
        firestore: firestore,
        firebaseAuth: _TestAuth(_TestUser('user-b')),
      );
      expect((await service.getPreferences()).expenseNotifications, isTrue);
      const updated = NotificationPreferences(
        expenseNotifications: false,
        budgetNotifications: true,
        goalReminders: false,
        unusualSpendingAlerts: true,
      );
      await service.updatePreferences(updated);
      final loaded = await service.getPreferences();
      expect(loaded.expenseNotifications, isFalse);
      expect(loaded.goalReminders, isFalse);
      expect(
        firestore.documents['users/user-b/notificationSettings/preferences'],
        updated.toMap(),
      );
    },
  );

  test(
    'preference write failures are returned as safe service errors',
    () async {
      final firestore = _MemoryFirestore()
        ..failure = FirebaseException(
          plugin: 'cloud_firestore',
          code: 'unavailable',
        );
      final service = NotificationService(
        firestore: firestore,
        firebaseAuth: _TestAuth(_TestUser('user-b')),
      );

      await expectLater(
        service.updatePreferences(const NotificationPreferences()),
        throwsA(
          isA<NotificationServiceException>().having(
            (error) => error.message,
            'message',
            contains('Network error'),
          ),
        ),
      );
      expect(
        firestore.documents,
        isNot(contains('users/user-b/notificationSettings/preferences')),
      );
    },
  );

  test('Firestore unavailable errors become safe service errors', () async {
    final firestore = _MemoryFirestore()
      ..failure = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
      );
    final service = NotificationService(
      firestore: firestore,
      firebaseAuth: _TestAuth(_TestUser('user-a')),
    );
    await expectLater(
      service.createIfAbsent(_notification('expense:1')),
      throwsA(
        isA<NotificationServiceException>().having(
          (error) => error.message,
          'message',
          contains('Network error'),
        ),
      ),
    );
  });

  test('notification ID mismatch is rejected before a write', () async {
    final firestore = _MemoryFirestore();
    final service = NotificationService(
      firestore: firestore,
      firebaseAuth: _TestAuth(_TestUser('user-a')),
    );
    await expectLater(
      service.createIfAbsent(
        AppNotification(
          id: 'wrong-id',
          category: NotificationCategory.expense,
          eventType: NotificationEventType.expenseRecorded,
          title: 'Expense',
          body: 'Recorded',
          createdAt: DateTime.utc(2026),
          deduplicationKey: 'expense:1',
        ),
      ),
      throwsA(isA<NotificationServiceException>()),
    );
    expect(firestore.documents, isEmpty);
  });
}
