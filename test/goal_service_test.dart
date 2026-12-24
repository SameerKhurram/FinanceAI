import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/services/goal_service.dart';

class _Firestore extends Fake implements FirebaseFirestore {}

class _UnauthenticatedAuth extends Fake implements FirebaseAuth {
  @override
  User? get currentUser => null;
}

void main() {
  test(
    'goal service requires an authenticated user before resolving collection',
    () async {
      final service = GoalService(
        firestore: _Firestore(),
        firebaseAuth: _UnauthenticatedAuth(),
      );
      expect(
        service.watchGoals,
        throwsA(
          isA<GoalServiceException>().having(
            (e) => e.message,
            'message',
            contains('sign in'),
          ),
        ),
      );
      await expectLater(
        service.createGoal(
          FinancialGoal(
            id: '',
            name: 'Trip',
            targetAmount: 10,
            initialSavedAmount: 0,
            targetDate: DateTime(2027),
          ),
        ),
        throwsA(
          isA<GoalServiceException>().having(
            (e) => e.message,
            'message',
            contains('sign in'),
          ),
        ),
      );
    },
  );
}
