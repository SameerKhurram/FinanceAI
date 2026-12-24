import 'dart:developer' as developer;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';

import '../models/app_notification.dart';
import '../models/finance_transaction.dart';
import 'notification_service.dart';
import 'unusual_spending_evaluator.dart';
import '../utils/sms_transaction_identity.dart';

class TransactionService {
  TransactionService({
    FirebaseFirestore? firestore,
    FirebaseAuth? firebaseAuth,
    NotificationService? notificationService,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance,
       _notificationService = notificationService;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _firebaseAuth;
  final NotificationService? _notificationService;

  NotificationService get _notifications =>
      _notificationService ??
      NotificationService(firestore: _firestore, firebaseAuth: _firebaseAuth);

  UnusualSpendingEvaluator get _unusualSpending =>
      UnusualSpendingEvaluator(notificationService: _notifications);

  String get _requireUserId {
    final user = _firebaseAuth.currentUser;
    if (user == null) {
      throw const TransactionServiceException(
        'Please sign in to manage your expenses.',
      );
    }
    return user.uid;
  }

  CollectionReference<Map<String, dynamic>> _collectionFor(String userId) {
    return _firestore
        .collection('users')
        .doc(userId)
        .collection('transactions');
  }

  Stream<List<FinanceTransaction>> watchTransactions() {
    final userId = _requireUserId;
    return _collectionFor(userId)
        .orderBy('date', descending: true)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map(FinanceTransaction.fromFirestore)
              .toList(growable: false),
        );
  }

  Future<List<FinanceTransaction>> getTransactions() async {
    try {
      final userId = _requireUserId;
      final snapshot = await _collectionFor(
        userId,
      ).orderBy('date', descending: true).get();
      return snapshot.docs
          .map(FinanceTransaction.fromFirestore)
          .toList(growable: false);
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to load transactions. Please try again.',
      );
    }
  }

  /// Phase 3 read filters malformed source fields before legacy model defaults.
  Future<List<FinanceTransaction>> getValidTransactionsForSavingPlan() async {
    try {
      final snapshot = await _collectionFor(_requireUserId).get();
      return snapshot.docs
          .where((doc) {
            final data = doc.data();
            final type = data['type'];
            final amount = data['amount'];
            final date = data['date'];
            return type is String &&
                TransactionType.isValid(type) &&
                amount is num &&
                amount.toDouble().isFinite &&
                amount > 0 &&
                (date is Timestamp ||
                    date is DateTime ||
                    (date is String && DateTime.tryParse(date) != null));
          })
          .map(FinanceTransaction.fromFirestore)
          .toList(growable: false);
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to load transactions. Please try again.',
      );
    }
  }

  /// Loads only transactions whose date falls within [start] (inclusive) and
  /// [end] (exclusive), for period summaries that do not need full history.
  Future<List<FinanceTransaction>> getValidTransactionsForPeriod(
    DateTime start,
    DateTime end,
  ) async {
    try {
      final snapshot = await _collectionFor(_requireUserId)
          .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
          .where('date', isLessThan: Timestamp.fromDate(end))
          .get();
      return snapshot.docs
          .where((doc) {
            final data = doc.data();
            final type = data['type'];
            final amount = data['amount'];
            return type is String &&
                TransactionType.isValid(type) &&
                amount is num &&
                amount.toDouble().isFinite &&
                amount > 0;
          })
          .map(FinanceTransaction.fromFirestore)
          .toList(growable: false);
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to load transactions. Please try again.',
      );
    }
  }

  Future<String> addTransaction(FinanceTransaction transaction) async {
    try {
      _validateTransaction(transaction);
      final userId = _requireUserId;
      final collection = _collectionFor(userId);
      final document = transaction.id.isEmpty
          ? collection.doc()
          : collection.doc(transaction.id);
      await document.set(transaction.toCreateMap());
      if (transaction.isExpense) {
        await _createExpenseNotification(
          notificationKey: 'expense:${document.id}',
          transaction: transaction.copyWith(id: document.id),
        );
        await _evaluateUnusualExpense(
          transaction.copyWith(id: document.id),
          await _recentExpenseHistory(transaction),
        );
      }
      return document.id;
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to save this expense. Please try again.',
      );
    }
  }

  Future<void> updateTransaction(FinanceTransaction transaction) async {
    try {
      _validateTransaction(transaction);
      final userId = _requireUserId;
      if (transaction.id.isEmpty) {
        throw const TransactionServiceException(
          'This expense could not be updated because it has no ID.',
        );
      }
      await _collectionFor(
        userId,
      ).doc(transaction.id).update(transaction.toUpdateMap());
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to update this expense. Please try again.',
      );
    }
  }

  Future<void> deleteTransaction(String transactionId) async {
    try {
      final userId = _requireUserId;
      await _collectionFor(userId).doc(transactionId).delete();
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to delete this expense. Please try again.',
      );
    }
  }

  Future<TransactionImportResult> importTransactions(
    List<FinanceTransaction> transactions,
  ) async {
    try {
      for (final transaction in transactions) {
        _validateTransaction(transaction);
      }
      final userId = _requireUserId;
      final collection = _collectionFor(userId);
      final existing = await _findExistingImportRecords(
        collection,
        transactions,
      );
      final existingFingerprints = existing.fingerprints;
      final existingSmsIdentities = existing.smsIdentities;

      var imported = 0;
      var duplicates = 0;
      final skipped = <String>[];
      final importedExpenses = <FinanceTransaction>[];

      for (final transaction in transactions) {
        final fingerprint = transaction.importFingerprint;
        final smsIdentity = SmsTransactionIdentity.fromTransaction(transaction);
        if (SmsTransactionIdentity.matchesExisting(
          transaction,
          fingerprints: existingFingerprints,
          smsIdentities: existingSmsIdentities,
        )) {
          duplicates += 1;
          skipped.add(transaction.description);
          continue;
        }

        final stableKey =
            smsIdentity ?? fingerprint ?? _fallbackImportKey(transaction);
        final document = collection.doc('import_${_hash(stableKey)}');
        var created = false;
        try {
          await _firestore.runTransaction((write) async {
            created = false;
            final stored = await write.get(document);
            if (stored.exists) return;
            write.set(document, transaction.toCreateMap());
            created = true;
          });
        } on Object {
          if (imported > 0) {
            await _createImportedExpenseNotification(importedExpenses);
            throw TransactionServiceException(
              'Imported $imported transaction(s) before an error. Re-importing is safe and will skip those already saved.',
            );
          }
          rethrow;
        }
        if (!created) {
          duplicates += 1;
          skipped.add(transaction.description);
          if (fingerprint != null) existingFingerprints.add(fingerprint);
          if (smsIdentity != null) existingSmsIdentities.add(smsIdentity);
          continue;
        }
        if (transaction.isExpense) {
          importedExpenses.add(transaction.copyWith(id: document.id));
        }
        if (fingerprint != null) {
          existingFingerprints.add(fingerprint);
        }
        if (smsIdentity != null) existingSmsIdentities.add(smsIdentity);
        imported += 1;
      }

      await _createImportedExpenseNotification(importedExpenses);

      // Compare each import only with records that existed before this batch.
      // A maximum of three individual alerts prevents a large CSV/SMS import
      // from flooding the user's inbox; FE1 remains grouped independently.
      if (importedExpenses.isNotEmpty) {
        final history = await _recentExpenseHistory(importedExpenses.first);
        await _unusualSpending.evaluateBatch(
          transactions: importedExpenses,
          history: history,
          maxAlerts: 3,
        );
      }

      return TransactionImportResult(
        imported: imported,
        duplicates: duplicates,
        skippedDescriptions: skipped,
      );
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to import transactions. Please try again.',
      );
    }
  }

  Future<List<Map<String, dynamic>>> _recentExpenseHistory(
    FinanceTransaction transaction,
  ) async {
    try {
      final query = _collectionFor(_requireUserId)
          .where(
            'date',
            isGreaterThanOrEqualTo: Timestamp.fromDate(
              transaction.date.subtract(const Duration(days: 90)),
            ),
          )
          .where(
            'date',
            isLessThanOrEqualTo: Timestamp.fromDate(transaction.date),
          );
      return _historyRecords((await query.get()).docs);
    } on Object {
      developer.log(
        'Unusual spending history lookup failed; alert evaluation skipped.',
        name: 'TransactionService',
      );
      return const [];
    }
  }

  List<Map<String, dynamic>> _historyRecords(
    Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> documents,
  ) => documents
      .map(
        (document) => <String, dynamic>{...document.data(), 'id': document.id},
      )
      .toList(growable: false);

  Future<bool> _evaluateUnusualExpense(
    FinanceTransaction transaction,
    Iterable<Map<String, dynamic>> history,
  ) => _unusualSpending.evaluate(transaction: transaction, history: history);

  Future<void> _createExpenseNotification({
    required String notificationKey,
    required FinanceTransaction transaction,
  }) async {
    await _createNotification(
      notificationKey: notificationKey,
      title: 'Expense recorded',
      body: _expenseNotificationBody(transaction),
    );
  }

  Future<void> _createImportedExpenseNotification(
    List<FinanceTransaction> importedExpenses,
  ) async {
    if (importedExpenses.isEmpty) return;
    if (importedExpenses.length == 1) {
      final transaction = importedExpenses.single;
      await _createExpenseNotification(
        notificationKey: 'expense:${transaction.id}',
        transaction: transaction,
      );
      return;
    }

    final batchId = _stableBatchId(
      importedExpenses.map((transaction) => transaction.id),
    );
    final total = importedExpenses.fold<double>(
      0,
      (accumulator, transaction) => accumulator + transaction.amount,
    );
    final amountSummary = total.isFinite && total >= 0
        ? '\nTotal: PKR ${_formatExpenseAmount(total)}'
        : '';
    await _createNotification(
      notificationKey: 'expense-import:$batchId',
      title: 'Expenses imported',
      body:
          '${importedExpenses.length} expenses imported successfully.$amountSummary',
    );
  }

  String _expenseNotificationBody(FinanceTransaction transaction) {
    final amount = transaction.amount.isFinite
        ? _formatExpenseAmount(transaction.amount)
        : 'Unavailable';
    final category = _notificationField(
      transaction.category,
      fallback: 'Uncategorized',
      maxCodeUnits: 80,
    );
    final description = _notificationField(
      _redactPrivateIdentifiers(transaction.description),
      fallback: 'Not provided',
      maxCodeUnits: 180,
    );
    final date = DateFormat('dd MMM yyyy', 'en_US').format(transaction.date);

    return 'Amount: PKR $amount\n'
        'Category: $category\n'
        'Description: $description\n'
        'Date: $date';
  }

  String _redactPrivateIdentifiers(String value) {
    final withoutAccountNumbers = value.replaceAll(
      RegExp(
        r'\b(?:account|acct|a/c)(?:\s+(?:number|no\.?))?\s*[:#-]?\s*[A-Za-z0-9-]{4,}\b',
        caseSensitive: false,
      ),
      '[account details redacted]',
    );
    return withoutAccountNumbers.replaceAll(
      RegExp(r'(?<!\d)\+?\d(?:[\s().-]*\d){6,}(?!\d)'),
      '[number redacted]',
    );
  }

  String _formatExpenseAmount(double amount) {
    final formatted = NumberFormat('#,##0.##', 'en_US').format(amount);
    return _notificationField(
      formatted,
      fallback: 'Unavailable',
      maxCodeUnits: 40,
    );
  }

  String _notificationField(
    String value, {
    required String fallback,
    required int maxCodeUnits,
  }) {
    final normalized = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return fallback;
    if (normalized.length <= maxCodeUnits) return normalized;

    final clipped = StringBuffer();
    var codeUnits = 0;
    for (final rune in normalized.runes) {
      final runeLength = rune > 0xFFFF ? 2 : 1;
      if (codeUnits + runeLength > maxCodeUnits - 1) break;
      clipped.writeCharCode(rune);
      codeUnits += runeLength;
    }
    return '$clipped…';
  }

  Future<void> _createNotification({
    required String notificationKey,
    required String title,
    required String body,
  }) async {
    try {
      final notifications = _notifications;
      final preferences = await notifications.getPreferences();
      if (!preferences.expenseNotifications) return;

      await notifications.createIfAbsent(
        AppNotification(
          id: AppNotification.documentIdForKey(notificationKey),
          category: NotificationCategory.expense,
          eventType: NotificationEventType.expenseRecorded,
          title: title,
          body: body,
          createdAt: DateTime.now(),
          deduplicationKey: notificationKey,
        ),
      );
    } on Object {
      // Notification delivery is secondary to saving the financial record.
    }
  }

  String _stableBatchId(Iterable<String> transactionIds) {
    final orderedIds = transactionIds.toList()..sort();
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask = BigInt.parse('FFFFFFFFFFFFFFFF', radix: 16);
    var hash = BigInt.parse('cbf29ce484222325', radix: 16);
    for (final codeUnit in orderedIds.join('\n').codeUnits) {
      hash = ((hash ^ BigInt.from(codeUnit)) * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  /// Returns stored fingerprints that match candidate transactions.
  /// Uses the same persisted fingerprint field as [importTransactions].
  Future<Set<String>> findExistingFingerprints(
    Iterable<String> fingerprints,
  ) async {
    try {
      final candidates = fingerprints.toSet();
      if (candidates.isEmpty) return <String>{};
      final userId = _requireUserId;
      final collection = _collectionFor(userId);
      final found = <String>{};
      final values = candidates.toList(growable: false);
      for (var offset = 0; offset < values.length; offset += 30) {
        final page = values.skip(offset).take(30).toList(growable: false);
        final snapshot = await collection
            .where('importFingerprint', whereIn: page)
            .get();
        found.addAll(
          snapshot.docs
              .map((doc) => doc.data()['importFingerprint'])
              .whereType<String>(),
        );
      }
      return found;
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to check imported transactions. Please try again.',
      );
    }
  }

  /// Finds candidate imports already present by fingerprint or, for SMS only,
  /// by normalized raw message and transaction identity. Uses one collection
  /// read for the entire scan batch.
  Future<Set<String>> findExistingImportDuplicates(
    Iterable<FinanceTransaction> transactions,
  ) async {
    try {
      final candidates = transactions.toList(growable: false);
      if (candidates.isEmpty) return <String>{};
      final userId = _requireUserId;
      final existing = await _findExistingImportRecords(
        _collectionFor(userId),
        candidates,
      );
      return candidates
          .where(
            (transaction) => SmsTransactionIdentity.matchesExisting(
              transaction,
              fingerprints: existing.fingerprints,
              smsIdentities: existing.smsIdentities,
            ),
          )
          .map((transaction) => transaction.importFingerprint)
          .whereType<String>()
          .toSet();
    } on TransactionServiceException {
      rethrow;
    } on FirebaseException catch (error) {
      throw TransactionServiceException.fromFirestore(error);
    } on Object {
      throw const TransactionServiceException(
        'Unable to check imported transactions. Please try again.',
      );
    }
  }

  Future<_ExistingImportRecords> _findExistingImportRecords(
    CollectionReference<Map<String, dynamic>> collection,
    Iterable<FinanceTransaction> candidates,
  ) async {
    final transactions = candidates.toList(growable: false);
    final fingerprints = <String>{};
    final smsIdentities = <String>{};
    final queryFingerprints = <String>{};
    for (final transaction in transactions) {
      final fingerprint = transaction.importFingerprint;
      if (fingerprint != null) {
        queryFingerprints.add(fingerprint);
        if (transaction.source == TransactionSource.csv &&
            transaction.isExpense) {
          queryFingerprints.add(
            fingerprint.replaceFirst('|${transaction.type}', ''),
          );
        }
      }
    }
    final values = queryFingerprints.toList(growable: false);
    for (var offset = 0; offset < values.length; offset += 30) {
      final page = values.skip(offset).take(30).toList(growable: false);
      final snapshot = await collection
          .where('importFingerprint', whereIn: page)
          .get();
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final fingerprint = data['importFingerprint'];
        if (fingerprint is String) fingerprints.add(fingerprint);
        if (data['source'] == TransactionSource.csv &&
            (data['type'] == null || data['type'] == TransactionType.expense) &&
            fingerprint is String &&
            !fingerprint.endsWith('|${TransactionType.expense}') &&
            !fingerprint.endsWith('|${TransactionType.income}')) {
          fingerprints.add('$fingerprint|${TransactionType.expense}');
        }
        final identity = SmsTransactionIdentity.fromStoredData(data);
        if (identity != null) smsIdentities.add(identity);
      }
    }
    if (transactions.any((item) => item.source == TransactionSource.sms)) {
      final sms = await collection
          .where('source', isEqualTo: TransactionSource.sms)
          .get();
      for (final doc in sms.docs) {
        final identity = SmsTransactionIdentity.fromStoredData(doc.data());
        if (identity != null) smsIdentities.add(identity);
      }
    }
    return _ExistingImportRecords(fingerprints, smsIdentities);
  }

  String _fallbackImportKey(FinanceTransaction transaction) =>
      '${transaction.source}|${transaction.type}|${transaction.date.toIso8601String()}|${transaction.amount.toStringAsFixed(2)}|${transaction.description.trim().toLowerCase()}';

  void _validateTransaction(FinanceTransaction transaction) {
    if (!TransactionType.isValid(transaction.type) ||
        !transaction.amount.isFinite ||
        transaction.amount <= 0 ||
        transaction.date.year < 1) {
      throw const TransactionServiceException(
        'Enter a valid transaction type, positive amount, and date.',
      );
    }
  }

  String _hash(String value) {
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask = BigInt.parse('FFFFFFFFFFFFFFFF', radix: 16);
    var hash = BigInt.parse('cbf29ce484222325', radix: 16);
    for (final codeUnit in value.codeUnits) {
      hash = ((hash ^ BigInt.from(codeUnit)) * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }
}

class _ExistingImportRecords {
  const _ExistingImportRecords(this.fingerprints, this.smsIdentities);
  final Set<String> fingerprints;
  final Set<String> smsIdentities;
}

class TransactionImportResult {
  const TransactionImportResult({
    required this.imported,
    required this.duplicates,
    required this.skippedDescriptions,
  });

  final int imported;
  final int duplicates;
  final List<String> skippedDescriptions;
}

class TransactionServiceException implements Exception {
  const TransactionServiceException(this.message);

  final String message;

  factory TransactionServiceException.fromFirestore(FirebaseException error) {
    switch (error.code) {
      case 'permission-denied':
        return const TransactionServiceException(
          'You do not have permission to access these transactions.',
        );
      case 'unavailable':
      case 'deadline-exceeded':
        return const TransactionServiceException(
          'Network error. Please check your internet connection and try again.',
        );
      default:
        return const TransactionServiceException(
          'Something went wrong while saving your expense. Please try again.',
        );
    }
  }

  @override
  String toString() => message;
}
