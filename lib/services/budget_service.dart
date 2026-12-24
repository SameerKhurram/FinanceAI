import 'dart:developer' as developer;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/category_budget.dart';
import '../utils/budget_validator.dart';

class BudgetService {
  BudgetService({FirebaseFirestore? firestore, FirebaseAuth? firebaseAuth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _firebaseAuth;

  CollectionReference<Map<String, dynamic>> get _collection {
    final user = _firebaseAuth.currentUser;
    if (user == null) {
      throw const BudgetServiceException(
        'Please sign in to manage your budgets.',
      );
    }
    return _firestore.collection('users').doc(user.uid).collection('budgets');
  }

  Stream<List<CategoryBudget>> watchBudgets() async* {
    try {
      await for (final snapshot in _collection.snapshots()) {
        final budgets = snapshot.docs
            .map(CategoryBudget.fromFirestore)
            .toList();
        budgets.sort((a, b) => a.category.compareTo(b.category));
        yield budgets;
      }
    } catch (error, stack) {
      throw _convertError(error, stack);
    }
  }

  /// Loads budgets for the requested year without reading archived years.
  Future<List<CategoryBudget>> getBudgetsForYear(int year) => _perform(
    () async {
      final snapshot = await _collection.where('year', isEqualTo: year).get();
      final budgets = snapshot.docs.map(CategoryBudget.fromFirestore).toList();
      budgets.sort((a, b) => a.category.compareTo(b.category));
      return budgets;
    },
  );

  Future<String> createBudget(CategoryBudget budget) => _perform(() async {
    final collection = _collection;
    _validate(budget);
    final document = collection.doc(budget.deterministicId);
    // A transaction prevents two simultaneous clients overwriting one budget.
    await _firestore.runTransaction((transaction) async {
      final existing = await transaction.get(document);
      if (existing.exists) {
        throw const BudgetServiceException(
          'This category already has a budget for this month. Edit the existing budget.',
        );
      }
      transaction.set(document, budget.toCreateMap());
    });
    return document.id;
  });

  Future<void> updateBudget(CategoryBudget budget) => _perform(() async {
    final collection = _collection;
    _validate(budget, requireId: true, allowLegacy: true);
    final document = collection.doc(budget.id);
    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(document);
      if (!snapshot.exists) {
        throw const BudgetServiceException('This budget no longer exists.');
      }
      final existing = CategoryBudget.fromFirestore(snapshot);
      if (existing.category != budget.category ||
          existing.month != budget.month ||
          existing.year != budget.year) {
        throw const BudgetServiceException(
          'Only the budget limit can be changed.',
        );
      }
      transaction.update(document, budget.toUpdateMap());
    });
  });

  Future<void> deleteBudget(CategoryBudget budget) => _perform(() async {
    final collection = _collection;
    _validate(budget, requireId: true, allowLegacy: true);
    await collection.doc(budget.id).delete();
  });

  void _validate(
    CategoryBudget budget, {
    bool requireId = false,
    bool allowLegacy = false,
  }) {
    final error = BudgetValidator.validate(
      category: budget.category,
      limit: budget.limit,
      month: budget.month,
      year: budget.year,
      allowLegacy: allowLegacy,
    );
    if (error != null) throw BudgetServiceException(error);
    if (requireId && budget.id != budget.deterministicId) {
      throw const BudgetServiceException('This budget has an invalid ID.');
    }
  }

  Future<T> _perform<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } catch (error, stack) {
      throw _convertError(error, stack);
    }
  }

  BudgetServiceException _convertError(Object error, StackTrace stack) {
    if (error is BudgetServiceException) return error;
    developer.log(
      'Budget operation failed',
      name: 'BudgetService',
      error: error,
      stackTrace: stack,
    );
    if (error is FirebaseException) {
      if (error.code == 'permission-denied') {
        return const BudgetServiceException(
          'You do not have permission to access these budgets.',
        );
      }
      if (error.code == 'unavailable' || error.code == 'deadline-exceeded') {
        return const BudgetServiceException(
          'Network error. Check your connection and try again.',
        );
      }
    }
    return const BudgetServiceException(
      'Unable to access budgets. Please try again.',
    );
  }
}

class BudgetServiceException implements Exception {
  const BudgetServiceException(this.message);
  final String message;
  @override
  String toString() => message;
}
