// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/goal_contribution.dart';
import 'package:ai_finance_app/services/goal_contribution_service.dart';
import 'package:ai_finance_app/services/goal_service.dart';

class _User extends Fake implements User {
  @override
  String get uid => 'user-1';
}

class _Auth extends Fake implements FirebaseAuth {
  @override
  User? get currentUser => _User();
}

class _Firestore extends Fake implements FirebaseFirestore {
  _Firestore(this.goalExists);
  final bool goalExists;
  final writes = <String, Map<String, dynamic>>{};

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _Collection(path, this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) => transactionHandler(_Transaction(this));
}

class _Collection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _Collection(this.path, this.firestore);
  @override
  final String path;
  @override
  final _Firestore firestore;

  @override
  DocumentReference<Map<String, dynamic>>? get parent {
    final separator = path.lastIndexOf('/');
    return separator < 0
        ? null
        : _Document(path.substring(0, separator), firestore);
  }

  @override
  DocumentReference<Map<String, dynamic>> doc([String? id]) =>
      _Document('$path/${id ?? 'new-doc'}', firestore);
}

class _Document extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _Document(this.path, this.firestore);
  @override
  final String path;
  @override
  final _Firestore firestore;
  @override
  String get id => path.split('/').last;
  @override
  CollectionReference<Map<String, dynamic>> collection(String name) =>
      _Collection('$path/$name', firestore);
  @override
  CollectionReference<Map<String, dynamic>> get parent =>
      _Collection(path.substring(0, path.lastIndexOf('/')), firestore);
}

class _Snapshot extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _Snapshot(this.id, this.exists);
  @override
  final String id;
  @override
  final bool exists;
  @override
  Map<String, dynamic>? data() => <String, dynamic>{};
}

class _Transaction extends Fake implements Transaction {
  _Transaction(this.firestore);
  final _Firestore firestore;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async =>
      _Snapshot(documentReference.id, firestore.goalExists)
          as DocumentSnapshot<T>;

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    firestore.writes[documentReference.path] = Map<String, dynamic>.from(
      data as Map<String, dynamic>,
    );
    return this;
  }
}

void main() {
  final contribution = GoalContribution(
    id: '',
    amount: 125,
    contributedAt: DateTime.now(),
  );

  test(
    'contribution create transaction checks parent and writes its child',
    () async {
      final firestore = _Firestore(true);
      final service = GoalContributionService(
        firestore: firestore,
        firebaseAuth: _Auth(),
      );

      final id = await service.addContribution('goal-1', contribution);

      expect(id, 'new-doc');
      expect(
        firestore.writes.keys.single,
        'users/user-1/goals/goal-1/contributions/new-doc',
      );
      expect(firestore.writes.values.single['amount'], 125);
    },
  );

  test(
    'contribution create rejects a missing parent without writing',
    () async {
      final firestore = _Firestore(false);
      final service = GoalContributionService(
        firestore: firestore,
        firebaseAuth: _Auth(),
      );

      await expectLater(
        service.addContribution('deleted-goal', contribution),
        throwsA(isA<GoalServiceException>()),
      );
      expect(firestore.writes, isEmpty);
    },
  );

  test('contributions require valid goal IDs', () {
    final service = GoalContributionService(
      firestore: _Firestore(true),
      firebaseAuth: _Auth(),
    );
    expect(
      () => service.collectionFor('bad/id'),
      throwsA(isA<GoalServiceException>()),
    );
  });
}
