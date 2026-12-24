import 'dart:developer' as developer;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/financial_goal.dart';

class GoalService {
  GoalService({FirebaseFirestore? firestore, FirebaseAuth? firebaseAuth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance;
  final FirebaseFirestore _firestore;
  final FirebaseAuth _firebaseAuth;

  CollectionReference<Map<String, dynamic>> get _collection {
    final user = _firebaseAuth.currentUser;
    if (user == null) {
      throw const GoalServiceException('Please sign in to manage your goals.');
    }
    return _firestore.collection('users').doc(user.uid).collection('goals');
  }

  Stream<List<FinancialGoal>> watchGoals() => _run(
    () => _collection.snapshots().map(
      (snapshot) => snapshot.docs
          .map(FinancialGoal.fromFirestore)
          .toList(growable: false),
    ),
  );

  Future<String> createGoal(FinancialGoal goal) => _perform(() async {
    final doc = _collection.doc();
    await doc.set(goal.toCreateMap());
    return doc.id;
  });

  Future<void> updateGoal(FinancialGoal goal) => _perform(() async {
    if (goal.id.isEmpty) {
      throw const GoalServiceException(
        'This goal has no ID and cannot be updated.',
      );
    }
    await _collection.doc(goal.id).update(goal.toUpdateMap());
  });

  Future<void> deleteGoal(String id) => _perform(() async {
    if (id.isEmpty) {
      throw const GoalServiceException(
        'This goal has no ID and cannot be deleted.',
      );
    }
    final goal = _collection.doc(id);
    final children = goal.collection('contributions');
    // Remove the parent first so transactional contribution creates can no
    // longer succeed while the subcollection is being cleaned up. Repeating
    // this operation safely resumes cleanup if a later batch fails.
    await goal.delete();
    while (true) {
      final page = await children.limit(450).get();
      final batch = _firestore.batch();
      for (final child in page.docs) {
        batch.delete(child.reference);
      }
      await batch.commit();
      if (page.docs.length < 450) break;
    }
  });

  Stream<T> _run<T>(Stream<T> Function() operation) {
    try {
      return operation().handleError((Object error, StackTrace stack) {
        throw _convert(error, stack);
      });
    } catch (error, stack) {
      throw _convert(error, stack);
    }
  }

  Future<T> _perform<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } catch (error, stack) {
      throw _convert(error, stack);
    }
  }

  GoalServiceException _convert(Object error, StackTrace stack) {
    if (error is GoalServiceException) return error;
    developer.log(
      'Goal operation failed',
      name: 'GoalService',
      error: error,
      stackTrace: stack,
    );
    if (error is FirebaseException) {
      if (error.code == 'permission-denied') {
        return const GoalServiceException(
          'You do not have permission to access these goals.',
        );
      }
      if (error.code == 'unavailable' || error.code == 'deadline-exceeded') {
        return const GoalServiceException(
          'Network error. Check your connection and try again.',
        );
      }
    }
    return const GoalServiceException(
      'Unable to access goals. Please try again.',
    );
  }
}

class GoalServiceException implements Exception {
  const GoalServiceException(this.message);
  final String message;
  @override
  String toString() => message;
}
