// These Firestore interfaces are sealed; lightweight fakes keep tests offline.
// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/app_notification.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/notification_preferences.dart';
import 'package:ai_finance_app/services/notification_service.dart';
import 'package:ai_finance_app/services/transaction_service.dart';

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
  int _nextId = 0;
  bool failWrites = false;
  int transactionWrites = 0;
  int? failAfterTransactionWrites;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _MemoryCollection(path, this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) => transactionHandler(_MemoryTransaction(this));

  String nextId() => 'tx-${++_nextId}';
}

class _MemoryCollection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _MemoryCollection(this.path, this.firestore);
  @override
  final String path;
  @override
  final _MemoryFirestore firestore;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? id]) =>
      _MemoryDocument('$path/${id ?? firestore.nextId()}', firestore);

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final prefix = '$path/';
    final documents = firestore.documents.entries
        .where((entry) => entry.key.startsWith(prefix))
        .where((entry) => !entry.key.substring(prefix.length).contains('/'))
        .map(
          (entry) => _MemoryQueryDocument(
            entry.key.substring(prefix.length),
            entry.value,
          ),
        )
        .toList(growable: false);
    return _MemoryQuerySnapshot(documents);
  }

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) => _MemoryQuery(this, [
    if (isEqualTo != null) (field.toString(), isEqualTo),
    if (whereIn != null) ('$field in', whereIn.toList()),
    if (isGreaterThanOrEqualTo != null) ('$field>=', isGreaterThanOrEqualTo),
    if (isLessThanOrEqualTo != null) ('$field<=', isLessThanOrEqualTo),
  ]);
}

class _MemoryQuery extends Fake implements Query<Map<String, dynamic>> {
  _MemoryQuery(this.collection, this.filters);
  final _MemoryCollection collection;
  final List<(String, Object?)> filters;

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) => _MemoryQuery(collection, [
    ...filters,
    if (isEqualTo != null) (field.toString(), isEqualTo),
    if (whereIn != null) ('$field in', whereIn.toList()),
    if (isGreaterThanOrEqualTo != null) ('$field>=', isGreaterThanOrEqualTo),
    if (isLessThanOrEqualTo != null) ('$field<=', isLessThanOrEqualTo),
  ]);

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final hasRangeFilter = filters.any(
      (filter) => filter.$1.endsWith('>=') || filter.$1.endsWith('<='),
    );
    final hasEqualityFilter = filters.any(
      (filter) =>
          !filter.$1.endsWith('>=') &&
          !filter.$1.endsWith('<=') &&
          !filter.$1.endsWith('>') &&
          !filter.$1.endsWith('<'),
    );
    if (hasRangeFilter && hasEqualityFilter) {
      throw FirebaseException(
        plugin: 'cloud_firestore',
        code: 'failed-precondition',
        message: 'The local fixture has no composite indexes.',
      );
    }

    final all = await collection.get(options);
    final docs = all.docs.where((doc) {
      for (final (field, expected) in filters) {
        final isLower = field.endsWith('>=');
        final isUpper = field.endsWith('<=');
        final isIn = field.endsWith(' in');
        final name = field.replaceAll(RegExp(r'[<>]=?$'), '');
        final cleanName = name.replaceAll(RegExp(r' in$'), '');
        final actual = doc.data()[cleanName];
        if (isIn && !(expected as List).contains(actual)) return false;
        if (!isLower && !isUpper && !isIn && actual != expected) return false;
        if ((isLower || isUpper) &&
            actual is Timestamp &&
            expected is Timestamp) {
          if (isLower && actual.compareTo(expected) < 0) return false;
          if (isUpper && actual.compareTo(expected) > 0) return false;
        }
      }
      return true;
    }).toList();
    return _MemoryQuerySnapshot(docs);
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
  CollectionReference<Map<String, dynamic>> collection(String name) =>
      _MemoryCollection('$path/$name', firestore);

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    if (firestore.failWrites) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    firestore.documents[path] = Map<String, dynamic>.from(data);
  }

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async => _MemoryQueryDocument(
    id,
    firestore.documents[path] ?? {},
    exists: firestore.documents.containsKey(path),
  );
}

class _MemoryQueryDocument extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _MemoryQueryDocument(this.id, this._data, {bool exists = true})
    : _exists = exists;
  @override
  final String id;
  final Map<String, dynamic> _data;
  final bool _exists;
  @override
  bool get exists => _exists;
  @override
  Map<String, dynamic> data() => _data;
}

class _MemoryQuerySnapshot extends Fake
    implements QuerySnapshot<Map<String, dynamic>> {
  _MemoryQuerySnapshot(this.docs);
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
}

class _MemoryTransaction extends Fake implements Transaction {
  _MemoryTransaction(this.firestore);
  final _MemoryFirestore firestore;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async =>
      _MemoryQueryDocument(
            documentReference.id,
            firestore.documents[documentReference.path] ?? {},
            exists: firestore.documents.containsKey(documentReference.path),
          )
          as DocumentSnapshot<T>;

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    if (firestore.failWrites ||
        (firestore.failAfterTransactionWrites != null &&
            firestore.transactionWrites >=
                firestore.failAfterTransactionWrites!)) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    if (documentReference.path.contains('/transactions/')) {
      firestore.transactionWrites++;
    }
    firestore.documents[documentReference.path] = Map<String, dynamic>.from(
      data as Map<String, dynamic>,
    );
    return this;
  }
}

class _RecordingNotifications implements NotificationService {
  NotificationPreferences preferences = const NotificationPreferences();
  Object? preferenceError;
  Object? createError;
  final Map<String, AppNotification> created = {};

  @override
  Future<NotificationPreferences> getPreferences() async {
    if (preferenceError case final error?) throw error;
    return preferences;
  }

  @override
  Future<bool> createIfAbsent(AppNotification notification) async {
    if (createError case final error?) throw error;
    if (created.containsKey(notification.deduplicationKey)) return false;
    created[notification.deduplicationKey] = notification;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

FinanceTransaction _transaction({
  String id = '',
  double amount = 1200,
  String category = 'Food',
  String description = 'Sample merchant',
  DateTime? date,
  String type = TransactionType.expense,
  String source = TransactionSource.manual,
  String? fingerprint,
  String? rawText,
}) => FinanceTransaction(
  id: id,
  amount: amount,
  description: description,
  category: category,
  date: date ?? DateTime(2026, 11, 21),
  type: type,
  source: source,
  importFingerprint: fingerprint,
  rawText: rawText,
);

class _Fixture {
  _Fixture({String? uid = 'user-1'})
    : firestore = _MemoryFirestore(),
      notifications = _RecordingNotifications(),
      auth = _TestAuth(uid == null ? null : _TestUser(uid)) {
    transactions = TransactionService(
      firestore: firestore,
      firebaseAuth: auth,
      notificationService: notifications,
    );
  }

  final _MemoryFirestore firestore;
  final _RecordingNotifications notifications;
  final _TestAuth auth;
  late final TransactionService transactions;
}

void _seedHistory(_Fixture fixture, {int count = 5, double amount = 1000}) {
  for (var i = 0; i < count; i++) {
    fixture.firestore.documents['users/user-1/transactions/history-$i'] = {
      'amount': amount,
      'category': 'Food',
      'type': TransactionType.expense,
      'date': Timestamp.fromDate(DateTime(2026, 11, 20 - i)),
    };
  }
}

void _seedHistoryWithAmounts(
  _Fixture fixture,
  List<num> amounts, {
  String category = 'Food',
}) {
  for (final entry in amounts.indexed) {
    fixture
        .firestore
        .documents['users/user-1/transactions/history-${entry.$1}'] = {
      'amount': entry.$2,
      'category': category,
      'type': TransactionType.expense,
      'date': Timestamp.fromDate(
        DateTime(2026, 11, 21).subtract(Duration(days: entry.$1 + 1)),
      ),
    };
  }
}

void main() {
  test('manual expense notification includes saved expense details', () async {
    final fixture = _Fixture();
    final transaction = _transaction(
      amount: 8000,
      category: 'Shopping',
      description: 'FYP Unusual Spending Demo',
      date: DateTime(2026, 11, 22),
      rawText: 'private bank SMS with account data',
    );
    final id = await fixture.transactions.addTransaction(transaction);
    expect(
      fixture.firestore.documents,
      contains('users/user-1/transactions/$id'),
    );
    expect(fixture.notifications.created, hasLength(1));
    final notice = fixture.notifications.created.values.single;
    expect(notice.eventType, NotificationEventType.expenseRecorded);
    expect(
      notice.body,
      'Amount: PKR 8,000\n'
      'Category: Shopping\n'
      'Description: FYP Unusual Spending Demo\n'
      'Date: 22 Nov 2026',
    );
    expect(notice.body, isNot(contains('private bank SMS')));
    expect(notice.deduplicationKey, 'expense:$id');
  });

  test('missing expense description uses a readable fallback', () async {
    final fixture = _Fixture();
    await fixture.transactions.addTransaction(_transaction(description: '  '));
    expect(
      fixture.notifications.created.values.single.body,
      contains('Description: Not provided'),
    );
  });

  test(
    'expense descriptions redact phone and labeled account numbers',
    () async {
      final fixture = _Fixture();
      await fixture.transactions.addTransaction(
        _transaction(
          description: 'Paid from account 987654321 to 0300 1234567',
        ),
      );
      final body = fixture.notifications.created.values.single.body;
      expect(body, isNot(contains('987654321')));
      expect(body, isNot(contains('0300 1234567')));
      expect(body, contains('[account details redacted]'));
      expect(body, contains('[number redacted]'));
    },
  );

  test(
    'expense notification details stay within Firestore body limit',
    () async {
      final fixture = _Fixture();
      await fixture.transactions.addTransaction(
        _transaction(
          description: List.filled(100, 'Purchase😀\nDetails ').join(),
        ),
      );
      final body = fixture.notifications.created.values.single.body;
      expect(body.length, lessThanOrEqualTo(500));
      expect(body, isNot(contains('\nDetails')));
    },
  );

  test(
    'manual high spend alerts after five previous same-category expenses',
    () async {
      final fixture = _Fixture();
      _seedHistoryWithAmounts(fixture, [
        1000,
        1200,
        900,
        1100,
        800,
      ], category: ' food ');

      final id = await fixture.transactions.addTransaction(
        _transaction(
          amount: 8000,
          category: 'Food',
          date: DateTime(2026, 11, 21),
        ),
      );

      final unusual = fixture.notifications.created.values
          .where(
            (notice) =>
                notice.eventType == NotificationEventType.unusualSpending,
          )
          .toList();
      expect(unusual, hasLength(1));
      expect(unusual.single.deduplicationKey, 'unusual:$id:unusual_spending');
      expect(
        fixture.notifications.created.values.where(
          (notice) => notice.eventType == NotificationEventType.expenseRecorded,
        ),
        hasLength(1),
      );
    },
  );

  test(
    'default notification service writes under the same authenticated user',
    () async {
      final fixture = _Fixture();
      final transactions = TransactionService(
        firestore: fixture.firestore,
        firebaseAuth: fixture.auth,
      );
      final transactionId = await transactions.addTransaction(_transaction());
      final notificationEntries = fixture.firestore.documents.entries
          .where((entry) => entry.key.startsWith('users/user-1/notifications/'))
          .toList();
      expect(notificationEntries, hasLength(1));
      expect(
        notificationEntries.single.value['notificationId'],
        notificationEntries.single.key.split('/').last,
      );
      expect(
        notificationEntries.single.value['deduplicationKey'],
        'expense:$transactionId',
      );
    },
  );

  test('income is saved without an expense notification', () async {
    final fixture = _Fixture();
    await fixture.transactions.addTransaction(
      _transaction(type: TransactionType.income),
    );
    expect(fixture.firestore.documents, hasLength(1));
    expect(fixture.notifications.created, isEmpty);
  });

  test('manual expense can create FE4 independently from FE1', () async {
    final fixture = _Fixture();
    _seedHistory(fixture);
    fixture.notifications.preferences = const NotificationPreferences(
      expenseNotifications: false,
    );
    final id = await fixture.transactions.addTransaction(
      _transaction(amount: 5000),
    );
    expect(fixture.notifications.created, hasLength(1));
    final notice = fixture.notifications.created.values.single;
    expect(notice.eventType, NotificationEventType.unusualSpending);
    expect(notice.deduplicationKey, 'unusual:$id:unusual_spending');
    expect(notice.body, isNot(contains('Sample merchant')));
  });

  test(
    'repeated unusual expense evaluation uses deterministic deduplication',
    () async {
      final fixture = _Fixture();
      _seedHistory(fixture);
      final expense = _transaction(id: 'stable-unusual-expense', amount: 5000);
      await fixture.transactions.addTransaction(expense);
      await fixture.transactions.addTransaction(expense);
      expect(fixture.notifications.created, hasLength(2));
      expect(
        fixture.notifications.created.keys,
        contains('unusual:stable-unusual-expense:unusual_spending'),
      );
    },
  );

  test(
    'unusual notification write failure does not fail a saved expense',
    () async {
      final fixture = _Fixture()
        ..notifications.createError = StateError('simulated write error');
      _seedHistory(fixture);
      final id = await fixture.transactions.addTransaction(
        _transaction(amount: 5000),
      );
      expect(
        fixture.firestore.documents,
        contains('users/user-1/transactions/$id'),
      );
    },
  );

  test('failed manual save creates no notification', () async {
    final fixture = _Fixture()..firestore.failWrites = true;
    await expectLater(
      fixture.transactions.addTransaction(_transaction()),
      throwsA(isA<TransactionServiceException>()),
    );
    expect(fixture.notifications.created, isEmpty);
  });

  test('one newly imported SMS expense creates one notice', () async {
    final fixture = _Fixture();
    final result = await fixture.transactions.importTransactions([
      _transaction(
        source: TransactionSource.sms,
        fingerprint: 'sms-one',
        rawText: 'private bank SMS body',
      ),
    ]);
    expect(result.imported, 1);
    final body = fixture.notifications.created.values.single.body;
    expect(
      body,
      'Amount: PKR 1,200\n'
      'Category: Food\n'
      'Description: Sample merchant\n'
      'Date: 21 Nov 2026',
    );
    expect(body, isNot(contains('private bank SMS body')));
  });

  test(
    'multiple SMS expenses create one grouped notice and skip income',
    () async {
      final fixture = _Fixture();
      final result = await fixture.transactions.importTransactions([
        _transaction(source: TransactionSource.sms, fingerprint: 'sms-a'),
        _transaction(source: TransactionSource.sms, fingerprint: 'sms-b'),
        _transaction(
          type: TransactionType.income,
          source: TransactionSource.sms,
          fingerprint: 'sms-income',
        ),
      ]);
      expect(result.imported, 3);
      expect(fixture.notifications.created, hasLength(1));
      expect(
        fixture.notifications.created.values.single.body,
        '2 expenses imported successfully.\nTotal: PKR 2,400',
      );
      expect(
        fixture.notifications.created.values.single.body,
        isNot(contains('Sample merchant')),
      );
      expect(
        fixture.notifications.created.values.single.deduplicationKey,
        startsWith('expense-import:'),
      );
    },
  );

  test('one newly imported CSV expense creates one notice', () async {
    final fixture = _Fixture();
    final result = await fixture.transactions.importTransactions([
      _transaction(source: TransactionSource.csv, fingerprint: 'csv-one'),
    ]);
    expect(result.imported, 1);
    expect(
      fixture.notifications.created.values.single.body,
      'Amount: PKR 1,200\n'
      'Category: Food\n'
      'Description: Sample merchant\n'
      'Date: 21 Nov 2026',
    );
  });

  test('multiple CSV expenses create one grouped notice', () async {
    final fixture = _Fixture();
    final result = await fixture.transactions.importTransactions([
      _transaction(source: TransactionSource.csv, fingerprint: 'csv-a'),
      _transaction(source: TransactionSource.csv, fingerprint: 'csv-b'),
      _transaction(source: TransactionSource.csv, fingerprint: 'csv-c'),
    ]);
    expect(result.imported, 3);
    expect(fixture.notifications.created, hasLength(1));
    expect(
      fixture.notifications.created.values.single.body,
      '3 expenses imported successfully.\nTotal: PKR 3,600',
    );
    expect(
      fixture.notifications.created.values.single.body,
      isNot(contains('Sample merchant')),
    );
  });

  test(
    'SMS and CSV imported expenses can create unusual-spending notices',
    () async {
      final sms = _Fixture();
      _seedHistory(sms);
      await sms.transactions.importTransactions([
        _transaction(
          amount: 5000,
          source: TransactionSource.sms,
          fingerprint: 'sms-unusual',
        ),
      ]);
      expect(
        sms.notifications.created.values.where(
          (notice) => notice.eventType == NotificationEventType.unusualSpending,
        ),
        hasLength(1),
      );

      final csv = _Fixture();
      _seedHistory(csv);
      await csv.transactions.importTransactions([
        _transaction(
          amount: 5000,
          source: TransactionSource.csv,
          fingerprint: 'csv-unusual',
        ),
      ]);
      expect(
        csv.notifications.created.values.where(
          (notice) => notice.eventType == NotificationEventType.unusualSpending,
        ),
        hasLength(1),
      );
    },
  );

  test(
    'bulk import limits unusual notices to three and excludes batch peers',
    () async {
      final fixture = _Fixture();
      _seedHistory(fixture);
      await fixture.transactions.importTransactions([
        for (var i = 0; i < 5; i++)
          _transaction(
            amount: 5000,
            source: TransactionSource.csv,
            fingerprint: 'batch-$i',
            date: DateTime(2026, 11, 21),
          ),
      ]);
      expect(
        fixture.notifications.created.values.where(
          (notice) => notice.eventType == NotificationEventType.unusualSpending,
        ),
        hasLength(3),
      );
      expect(
        fixture.notifications.created.values.where(
          (notice) => notice.eventType == NotificationEventType.expenseRecorded,
        ),
        hasLength(1),
      );
    },
  );

  test(
    'disabled unusual preference leaves FE1 expense notice enabled',
    () async {
      final fixture = _Fixture()
        ..notifications.preferences = const NotificationPreferences(
          unusualSpendingAlerts: false,
        );
      _seedHistory(fixture);
      await fixture.transactions.addTransaction(_transaction(amount: 5000));
      expect(fixture.notifications.created, hasLength(1));
      expect(
        fixture.notifications.created.values.single.eventType,
        NotificationEventType.expenseRecorded,
      );
    },
  );

  test('duplicate CSV retry creates no second notification', () async {
    final fixture = _Fixture();
    final expense = _transaction(
      source: TransactionSource.csv,
      fingerprint: 'csv-stable',
    );
    expect(
      (await fixture.transactions.importTransactions([expense])).imported,
      1,
    );
    final retry = await fixture.transactions.importTransactions([expense]);
    expect(retry.imported, 0);
    expect(retry.duplicates, 1);
    expect(fixture.notifications.created, hasLength(1));
  });

  test('failed import creates no notification', () async {
    final fixture = _Fixture()..firestore.failWrites = true;
    await expectLater(
      fixture.transactions.importTransactions([
        _transaction(source: TransactionSource.csv, fingerprint: 'csv-fail'),
      ]),
      throwsA(isA<TransactionServiceException>()),
    );
    expect(fixture.notifications.created, isEmpty);
  });

  test(
    'partial import failure reports committed count and safe retry is idempotent',
    () async {
      final fixture = _Fixture();
      fixture.firestore.failAfterTransactionWrites = 1;
      final rows = [
        _transaction(source: TransactionSource.csv, fingerprint: 'partial-1'),
        _transaction(source: TransactionSource.csv, fingerprint: 'partial-2'),
      ];

      await expectLater(
        fixture.transactions.importTransactions(rows),
        throwsA(
          isA<TransactionServiceException>().having(
            (error) => error.message,
            'message',
            contains('Imported 1 transaction(s)'),
          ),
        ),
      );
      expect(
        fixture.firestore.documents.keys
            .where((path) => path.contains('/transactions/'))
            .length,
        1,
      );

      fixture.firestore.failAfterTransactionWrites = null;
      final retry = await fixture.transactions.importTransactions(rows);
      expect(retry.imported, 1);
      expect(retry.duplicates, 1);
      expect(
        fixture.firestore.documents.keys
            .where((path) => path.contains('/transactions/'))
            .length,
        2,
      );
    },
  );

  test('disabled preference suppresses manual and imported alerts', () async {
    final fixture = _Fixture()
      ..notifications.preferences = const NotificationPreferences(
        expenseNotifications: false,
      );
    await fixture.transactions.addTransaction(_transaction());
    await fixture.transactions.importTransactions([
      _transaction(source: TransactionSource.csv, fingerprint: 'csv-disabled'),
    ]);
    expect(fixture.firestore.documents, hasLength(2));
    expect(fixture.notifications.created, isEmpty);
  });

  test(
    'retries with the same transaction identity remain idempotent',
    () async {
      final fixture = _Fixture();
      final expense = _transaction(id: 'stable-expense-id');
      await fixture.transactions.addTransaction(expense);
      await fixture.transactions.addTransaction(expense);
      expect(fixture.notifications.created, hasLength(1));
      expect(
        fixture.notifications.created.keys.single,
        'expense:stable-expense-id',
      );
    },
  );

  test('notification failure does not fail an already saved expense', () async {
    final fixture = _Fixture()
      ..notifications.createError = StateError('simulated alert failure');
    final id = await fixture.transactions.addTransaction(_transaction());
    expect(
      fixture.firestore.documents,
      contains('users/user-1/transactions/$id'),
    );
    expect(fixture.notifications.created, isEmpty);
  });

  test(
    'preference read failure does not fail an already saved expense',
    () async {
      final fixture = _Fixture()
        ..notifications.preferenceError = StateError('simulated read failure');
      final id = await fixture.transactions.addTransaction(_transaction());
      expect(
        fixture.firestore.documents,
        contains('users/user-1/transactions/$id'),
      );
      expect(fixture.notifications.created, isEmpty);
    },
  );

  test('missing authentication fails before saving or notifying', () async {
    final fixture = _Fixture(uid: null);
    await expectLater(
      fixture.transactions.addTransaction(_transaction()),
      throwsA(isA<TransactionServiceException>()),
    );
    expect(fixture.firestore.documents, isEmpty);
    expect(fixture.notifications.created, isEmpty);
  });

  test(
    'imports preserve income records while notifying only expenses',
    () async {
      final fixture = _Fixture();
      final result = await fixture.transactions.importTransactions([
        _transaction(
          type: TransactionType.income,
          source: TransactionSource.csv,
          fingerprint: 'income',
        ),
        _transaction(source: TransactionSource.csv, fingerprint: 'expense'),
      ]);
      expect(result.imported, 2);
      expect(fixture.firestore.documents, hasLength(2));
      expect(fixture.notifications.created, hasLength(1));
      expect(
        fixture.notifications.created.values.single.body,
        'Amount: PKR 1,200\n'
        'Category: Food\n'
        'Description: Sample merchant\n'
        'Date: 21 Nov 2026',
      );
    },
  );
}
