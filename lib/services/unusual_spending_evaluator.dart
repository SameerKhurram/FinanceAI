import 'dart:developer' as developer;

import '../models/app_notification.dart';
import '../models/finance_transaction.dart';
import 'notification_service.dart';
import 'unusual_spending_detector.dart';

class UnusualSpendingEvaluator {
  UnusualSpendingEvaluator({
    required NotificationService notificationService,
    UnusualSpendingDetector detector = const UnusualSpendingDetector(),
  }) : _notificationService = notificationService,
       _detector = detector;

  final NotificationService _notificationService;
  final UnusualSpendingDetector _detector;

  Future<bool> evaluate({
    required FinanceTransaction transaction,
    required Iterable<Map<String, dynamic>> history,
  }) async {
    try {
      if (transaction.id.trim().isEmpty ||
          !_detector.isUnusual(transaction: transaction, history: history)) {
        return false;
      }
      final preferences = await _notificationService.getPreferences();
      if (!preferences.unusualSpendingAlerts) return false;
      await _createNotification(transaction);
      return true;
    } on Object {
      developer.log(
        'Unusual spending alert evaluation failed.',
        name: 'UnusualSpendingEvaluator',
      );
      return false;
    }
  }

  /// Evaluates a bulk import with one preference read and a strict alert cap.
  Future<int> evaluateBatch({
    required Iterable<FinanceTransaction> transactions,
    required Iterable<Map<String, dynamic>> history,
    int maxAlerts = 3,
  }) async {
    try {
      if (maxAlerts <= 0) return 0;
      final candidates = transactions
          .where(
            (transaction) =>
                transaction.id.trim().isNotEmpty &&
                _detector.isUnusual(transaction: transaction, history: history),
          )
          .take(maxAlerts)
          .toList(growable: false);
      if (candidates.isEmpty ||
          !(await _notificationService.getPreferences())
              .unusualSpendingAlerts) {
        return 0;
      }
      var created = 0;
      for (final transaction in candidates) {
        if (await _createNotification(transaction)) created++;
      }
      return created;
    } on Object {
      developer.log(
        'Unusual spending batch evaluation failed.',
        name: 'UnusualSpendingEvaluator',
      );
      return 0;
    }
  }

  Future<bool> _createNotification(FinanceTransaction transaction) {
    final key = 'unusual:${transaction.id}:unusual_spending';
    return _notificationService.createIfAbsent(
      AppNotification(
        id: AppNotification.documentIdForKey(key),
        category: NotificationCategory.unusualSpending,
        eventType: NotificationEventType.unusualSpending,
        title: 'Unusually high spending',
        body: 'An expense is unusually high compared with recent spending.',
        createdAt: DateTime.now(),
        deduplicationKey: key,
        context: {'transactionId': transaction.id},
      ),
    );
  }
}
