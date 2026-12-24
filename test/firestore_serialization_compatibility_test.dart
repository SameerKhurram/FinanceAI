import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/models/app_notification.dart';
import 'package:ai_finance_app/models/category_budget.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/financial_goal.dart';
import 'package:ai_finance_app/models/goal_contribution.dart';
import 'package:ai_finance_app/models/notification_preferences.dart';
import 'package:ai_finance_app/models/user_profile.dart';

void main() {
  group('Firestore model serialization contract', () {
    test('profile create fields and optional risk preference update', () {
      const profile = UserProfile(
        id: 'user-a',
        name: 'FinanceAI User',
        email: 'owner@example.com',
      );

      expect(
        profile.toCreateMap().keys,
        unorderedEquals(['name', 'email', 'createdAt']),
      );
      expect(profile.toCreateMap()['createdAt'], isA<FieldValue>());
      expect(
        UserProfile.investmentRiskPreferenceUpdate(null),
        containsPair('investmentRiskPreference', isA<FieldValue>()),
      );
    });

    test('transaction create and update maps retain nullable import fields', () {
      final transaction = FinanceTransaction(
        id: '',
        amount: 1250.5,
        description: 'Grocery store',
        category: 'Food',
        date: DateTime.utc(2026, 11, 20, 12),
        type: TransactionType.expense,
        source: TransactionSource.sms,
        categorySource: CategorySource.ai,
        rawText: 'SMS transaction text',
        importFingerprint: 'sms-fingerprint',
      );
      final create = transaction.toCreateMap();
      final update = transaction.toUpdateMap();

      expect(
        create.keys,
        unorderedEquals([
          'amount', 'description', 'category', 'date', 'type', 'source',
          'categorySource', 'merchant', 'rawText', 'importFingerprint',
          'createdAt', 'updatedAt',
        ]),
      );
      expect(create['date'], isA<Timestamp>());
      expect(create['merchant'], isNull);
      expect(create['rawText'], 'SMS transaction text');
      expect(create['importFingerprint'], 'sms-fingerprint');
      expect(create['createdAt'], isA<FieldValue>());
      expect(create['updatedAt'], isA<FieldValue>());
      expect(update, isNot(contains('createdAt')));
      expect(update['updatedAt'], isA<FieldValue>());
      expect(update['merchant'], isNull);
    });

    test('budget create and update maps match the rule update boundary', () {
      const budget = CategoryBudget(
        id: '2026_11_Food',
        category: 'Food',
        limit: 25000,
        month: 11,
        year: 2026,
      );

      expect(
        budget.toCreateMap().keys,
        unorderedEquals([
          'category', 'limit', 'month', 'year', 'createdAt', 'updatedAt',
        ]),
      );
      expect(
        budget.copyWith(limit: 30000).toUpdateMap().keys,
        unorderedEquals(['limit', 'updatedAt']),
      );
    });

    test('goal create omits a null category and update writes it as null', () {
      final goal = FinancialGoal(
        id: 'goal-a',
        name: 'Emergency fund',
        targetAmount: 100000,
        initialSavedAmount: 0,
        targetDate: DateTime.utc(2027, 11, 20),
      );
      final create = goal.toCreateMap();
      final update = goal.toUpdateMap();

      expect(create, isNot(contains('category')));
      expect(update, containsPair('category', isNull));
      expect(create['targetDate'], isA<Timestamp>());
      expect(create['createdAt'], isA<FieldValue>());
      expect(create['updatedAt'], isA<FieldValue>());
      expect(update, isNot(contains('createdAt')));
    });

    test('contribution create fields and server timestamp match the rules', () {
      final contribution = GoalContribution(
        id: '',
        amount: 500,
        contributedAt: DateTime.utc(2026, 11, 20),
      );
      final create = contribution.toCreateMap();

      expect(
        create.keys,
        unorderedEquals(['amount', 'contributedAt', 'createdAt']),
      );
      expect(create['contributedAt'], isA<Timestamp>());
      expect(create['createdAt'], isA<FieldValue>());
    });

    test('notification and preference maps keep their established shapes', () {
      final notification = AppNotification(
        id: 'expense%3Atx-1',
        category: NotificationCategory.expense,
        eventType: NotificationEventType.expenseRecorded,
        title: 'Expense recorded',
        body: 'Amount: PKR 1,250.50',
        createdAt: DateTime.utc(2026, 11, 20),
        deduplicationKey: 'expense:tx-1',
        context: const {'transactionId': 'tx-1'},
      );

      expect(
        notification.toMap().keys,
        unorderedEquals([
          'notificationId', 'category', 'eventType', 'title', 'body',
          'createdAt', 'readAt', 'deduplicationKey', 'context',
        ]),
      );
      expect(notification.toMap()['createdAt'], isA<Timestamp>());
      expect(notification.toMap()['readAt'], isNull);
      expect(
        const NotificationPreferences().toMap().keys,
        unorderedEquals([
          'expenseNotifications', 'budgetNotifications', 'goalReminders',
          'unusualSpendingAlerts',
        ]),
      );
    });
  });
}
