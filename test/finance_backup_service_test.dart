// These Firebase interfaces are sealed; the in-memory fakes keep the tests
// local and ensure no real user data or Firebase project is contacted.
// ignore_for_file: subtype_of_sealed_class

import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_finance_app/services/finance_backup_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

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
  int transactionCount = 0;
  int? failOnTransaction;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _MemoryCollection(path, this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    transactionCount++;
    if (transactionCount == failOnTransaction) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    final transaction = _MemoryTransaction(this);
    final result = await transactionHandler(transaction);
    transaction.commit();
    return result;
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
  DocumentReference<Map<String, dynamic>> doc([String? id]) =>
      _MemoryDocument('$path/${id ?? 'generated'}', firestore);

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final prefix = '$path/';
    final docs = firestore.documents.entries
        .where((entry) {
          if (!entry.key.startsWith(prefix)) return false;
          return !entry.key.substring(prefix.length).contains('/');
        })
        .map(
          (entry) => _MemoryQueryDocument(
            _MemoryDocument(entry.key, firestore),
            entry.value,
          ),
        )
        .toList(growable: false);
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
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async => _MemorySnapshot(
    this,
    firestore.documents[path] == null
        ? null
        : Map<String, dynamic>.from(firestore.documents[path]!),
  );
}

class _MemorySnapshot extends Fake
    implements DocumentSnapshot<Map<String, dynamic>> {
  _MemorySnapshot(this.reference, this._data);
  @override
  final DocumentReference<Map<String, dynamic>> reference;
  final Map<String, dynamic>? _data;
  @override
  String get id => reference.id;
  @override
  bool get exists => _data != null;
  @override
  Map<String, dynamic>? data() => _data;
}

class _MemoryQueryDocument extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _MemoryQueryDocument(this.reference, this._data);
  @override
  final DocumentReference<Map<String, dynamic>> reference;
  final Map<String, dynamic> _data;
  @override
  String get id => reference.id;
  @override
  bool get exists => true;
  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);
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
  final Map<String, Map<String, dynamic>> writes = {};

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async =>
      _MemorySnapshot(
            documentReference as DocumentReference<Map<String, dynamic>>,
            firestore.documents[documentReference.path],
          )
          as DocumentSnapshot<T>;

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    writes[documentReference.path] = Map<String, dynamic>.from(
      data as Map<String, dynamic>,
    );
    return this;
  }

  void commit() => firestore.documents.addAll(writes);
}

void main() {
  const password = 'correct horse battery staple';
  const uid = 'synthetic-user';

  late _MemoryFirestore firestore;
  late FinanceBackupService service;

  setUp(() {
    firestore = _MemoryFirestore();
    final user = _MemoryDocument('users/$uid', firestore);
    firestore.documents[user.path] = {
      'name': 'Test User',
      'email': 'test@example.invalid',
      'createdAt': Timestamp.fromDate(DateTime.utc(2026, 1, 2)),
      'investmentRiskPreference': 'medium',
    };
    firestore.documents['users/$uid/transactions/tx-id'] = {
      'amount': 1250.75,
      'description': 'Test purchase',
      'category': 'Food',
      'date': Timestamp.fromDate(DateTime.utc(2026, 2, 3, 4, 5)),
      'type': 'expense',
      'source': 'csv',
      'categorySource': 'user',
      'importFingerprint': 'synthetic-fingerprint',
      'createdAt': Timestamp.fromDate(DateTime.utc(2026, 2, 3)),
      'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 2, 3)),
    };
    firestore.documents['users/$uid/budgets/budget-id'] = {
      'category': 'Food',
      'limit': 8000.0,
      'month': 2,
      'year': 2026,
      'createdAt': Timestamp.fromDate(DateTime.utc(2026, 1, 1)),
      'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 1, 1)),
    };
    firestore.documents['users/$uid/goals/goal-id'] = {
      'name': 'Emergency fund',
      'category': 'Emergency Fund',
      'targetAmount': 50000.0,
      'initialSavedAmount': 1000.0,
      'targetDate': Timestamp.fromDate(DateTime.utc(2027, 1, 1)),
      'createdAt': Timestamp.fromDate(DateTime.utc(2026, 1, 1)),
      'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 1, 1)),
    };
    firestore
        .documents['users/$uid/goals/goal-id/contributions/contribution-id'] = {
      'amount': 250.5,
      'contributedAt': Timestamp.fromDate(DateTime.utc(2026, 2, 5)),
      'createdAt': Timestamp.fromDate(DateTime.utc(2026, 2, 5)),
    };
    firestore.documents['users/$uid/notificationSettings/preferences'] = {
      'expenseNotifications': true,
      'budgetNotifications': false,
      'goalReminders': true,
      'unusualSpendingAlerts': true,
    };
    service = FinanceBackupService(
      firestore: firestore,
      firebaseAuth: _TestAuth(_TestUser(uid)),
      clock: () => DateTime.utc(2026, 3, 1),
    );
  });

  test('backup restores IDs, values, dates, and goal contributions', () async {
    final file = await service.createBackupFile(password);
    expect(utf8.decode(file), isNot(contains('Test purchase')));

    final sourceDocuments = Map<String, Map<String, dynamic>>.from(
      firestore.documents,
    );
    firestore.documents.removeWhere(
      (path, _) => path.startsWith('users/$uid/'),
    );
    firestore.documents.remove('users/$uid');
    final backup = await service.validateBackupFile(file, password);
    expect(backup.counts.total, 6);
    expect(backup.counts.potentiallyRestorable, 6);

    final result = await service.restoreBackup(backup);
    expect(result.restored, 6);
    expect(result.failed, 0);
    expect(firestore.documents.keys, containsAll(sourceDocuments.keys));
    expect(
      (firestore.documents['users/$uid/transactions/tx-id']!['amount'] as num)
          .toDouble(),
      1250.75,
    );
    expect(
      (firestore.documents['users/$uid/transactions/tx-id']!['date']
              as Timestamp)
          .toDate()
          .toUtc(),
      DateTime.utc(2026, 2, 3, 4, 5),
    );
    expect(
      firestore
          .documents['users/$uid/goals/goal-id/contributions/contribution-id']!['amount'],
      250.5,
    );
    expect(
      firestore.documents['users/$uid/transactions/tx-id']!['createdAt'],
      isA<FieldValue>(),
    );
  });

  test('repeated restore skips existing records without duplicates', () async {
    final file = await service.createBackupFile(password);
    final backup = await service.validateBackupFile(file, password);
    final first = await service.restoreBackup(backup);
    final documentCount = firestore.documents.length;
    final second = await service.restoreBackup(backup);
    expect(first.restored, 0);
    expect(second.skipped, 6);
    expect(second.restored, 0);
    expect(firestore.documents, hasLength(documentCount));
  });

  test(
    'wrong password and damaged backup are rejected before writes',
    () async {
      final file = await service.createBackupFile(password);
      final before = Map<String, Map<String, dynamic>>.from(
        firestore.documents,
      );
      await expectLater(
        service.validateBackupFile(file, 'incorrect password'),
        throwsA(isA<FinanceBackupException>()),
      );
      await expectLater(
        service.validateBackupFile(Uint8List.fromList([1, 2, 3]), password),
        throwsA(isA<FinanceBackupException>()),
      );
      expect(firestore.documents, before);
    },
  );

  test('backup created for another UID is rejected', () async {
    final file = await service.createBackupFile(password);
    final otherUserService = FinanceBackupService(
      firestore: firestore,
      firebaseAuth: _TestAuth(_TestUser('different-user')),
    );
    await expectLater(
      otherUserService.validateBackupFile(file, password),
      throwsA(isA<FinanceBackupException>()),
    );
  });

  test('existing records are skipped and never overwritten', () async {
    final file = await service.createBackupFile(password);
    firestore.documents.removeWhere(
      (path, _) => path != 'users/$uid/transactions/tx-id',
    );
    final existing = Map<String, dynamic>.from(
      firestore.documents['users/$uid/transactions/tx-id']!,
    )..['amount'] = 999.0;
    firestore.documents['users/$uid/transactions/tx-id'] = existing;
    final backup = await service.validateBackupFile(file, password);
    final result = await service.restoreBackup(backup);
    expect(result.skipped, 1);
    expect(
      firestore.documents['users/$uid/transactions/tx-id']!['amount'],
      999.0,
    );
  });

  test(
    'legacy custom categories remain backed up and are rule-blocked safely',
    () async {
      firestore.documents['users/$uid/transactions/tx-id']!['category'] =
          'Old merchant class';
      firestore.documents['users/$uid/goals/goal-id']!['category'] =
          'Old custom goal';
      final file = await service.createBackupFile(password);
      firestore.documents.remove('users/$uid/transactions/tx-id');
      firestore.documents.remove('users/$uid/goals/goal-id');
      firestore.documents.remove(
        'users/$uid/goals/goal-id/contributions/contribution-id',
      );

      final backup = await service.validateBackupFile(file, password);
      expect(backup.counts.ruleBlocked, 3);
      final result = await service.restoreBackup(backup);
      expect(result.ruleBlocked, 3);
      expect(
        firestore.documents.containsKey('users/$uid/transactions/tx-id'),
        isFalse,
      );
      expect(
        firestore.documents.containsKey('users/$uid/goals/goal-id'),
        isFalse,
      );
      expect(
        firestore.documents.containsKey(
          'users/$uid/goals/goal-id/contributions/contribution-id',
        ),
        isFalse,
      );
    },
  );

  test(
    'partial interruption is reported and retry finishes missing records',
    () async {
      final documents = Map<String, Map<String, dynamic>>.from(
        firestore.documents,
      );
      for (var i = 0; i < 101; i++) {
        documents['users/$uid/transactions/tx-$i'] = {
          'amount': 10.0 + i,
          'description': 'Synthetic $i',
          'category': 'Food',
          'date': Timestamp.fromDate(DateTime.utc(2026, 2, 3)),
          'type': 'expense',
          'source': 'manual',
          'categorySource': 'user',
          'createdAt': Timestamp.fromDate(DateTime.utc(2026, 2, 3)),
          'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 2, 3)),
        };
      }
      firestore.documents
        ..clear()
        ..addAll(documents);
      final file = await service.createBackupFile(password);
      firestore.documents.clear();
      final backup = await service.validateBackupFile(file, password);
      firestore.failOnTransaction = 4;
      final partial = await service.restoreBackup(backup);
      expect(partial.restored, 102);
      expect(partial.failed, 2);
      expect(partial.remaining, 3);
      firestore.failOnTransaction = null;
      final retry = await service.restoreBackup(backup);
      expect(retry.skipped, 102);
      expect(retry.restored, 5);
      expect(retry.failed, 0);
      expect(
        firestore.documents.containsKey(
          'users/$uid/goals/goal-id/contributions/contribution-id',
        ),
        isTrue,
      );
    },
  );
}
