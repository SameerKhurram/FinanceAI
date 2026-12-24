import 'dart:developer' as developer;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/goal_contribution.dart';
import '../utils/contribution_validator.dart';
import 'goal_service.dart';

class GoalContributionService {
  GoalContributionService({
    FirebaseFirestore? firestore,
    FirebaseAuth? firebaseAuth,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = firebaseAuth ?? FirebaseAuth.instance;
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  CollectionReference<Map<String, dynamic>> collectionFor(String goalId) {
    final user = _auth.currentUser;
    if (user == null) {
      throw const GoalServiceException('Please sign in to manage your goals.');
    }
    if (goalId.isEmpty || goalId.contains('/')) {
      throw const GoalServiceException('Invalid goal ID.');
    }
    return _firestore
        .collection('users')
        .doc(user.uid)
        .collection('goals')
        .doc(goalId)
        .collection('contributions');
  }

  Stream<List<GoalContribution>> watchContributions(String goalId) {
    try {
      return collectionFor(goalId)
          .orderBy('contributedAt', descending: true)
          .snapshots()
          .map(
            (snapshot) => snapshot.docs
                .map(GoalContribution.fromFirestore)
                .toList(growable: false),
          )
          .handleError((Object error, StackTrace _) {
            developer.log(
              'Contribution stream failed',
              name: 'GoalContributionService',
            );
            throw GoalServiceException(
              error is FirebaseException && error.code == 'permission-denied'
                  ? 'You do not have permission to access these contributions.'
                  : 'Unable to load contributions. Please try again.',
            );
          });
    } on GoalServiceException {
      rethrow;
    }
  }

  Future<String> addContribution(
    String goalId,
    GoalContribution contribution,
  ) async {
    if (ContributionValidator.amount(contribution.amount.toString()) != null ||
        ContributionValidator.date(
              contribution.contributedAt,
              DateTime.now(),
            ) !=
            null) {
      throw const GoalServiceException(
        'Enter a positive amount and a date no later than today.',
      );
    }
    try {
      final collection = collectionFor(goalId);
      final parent = collection.parent!;
      final doc = collection.doc();
      await _firestore.runTransaction((transaction) async {
        final goalSnapshot = await transaction.get(parent);
        if (!goalSnapshot.exists) {
          throw const GoalServiceException('This goal no longer exists.');
        }
        transaction.set(doc, contribution.toCreateMap());
      });
      return doc.id;
    } on GoalServiceException {
      rethrow;
    } on FirebaseException catch (e) {
      throw GoalServiceException(
        e.code == 'permission-denied'
            ? 'You do not have permission to add a contribution.'
            : 'Unable to save contribution. Please try again.',
      );
    }
  }

  Future<void> deleteContribution(String goalId, String contributionId) async {
    if (contributionId.isEmpty || contributionId.contains('/')) {
      throw const GoalServiceException('Invalid contribution ID.');
    }
    try {
      await collectionFor(goalId).doc(contributionId).delete();
    } on GoalServiceException {
      rethrow;
    } on FirebaseException {
      throw const GoalServiceException(
        'Unable to delete contribution. Please try again.',
      );
    }
  }
}
