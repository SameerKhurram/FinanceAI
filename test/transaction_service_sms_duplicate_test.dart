import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/utils/sms_transaction_identity.dart';
import 'package:ai_finance_app/utils/transaction_validator.dart';

FinanceTransaction _transaction({
  String source = TransactionSource.sms,
  String type = TransactionType.expense,
  String description = 'Uber ride to office',
  String rawText = 'PKR 2500 debited for Uber ride to office',
  double amount = 2500,
  DateTime? date,
  String? fingerprint,
}) {
  final resolvedDate = date ?? DateTime(2026, 11, 15);
  return FinanceTransaction(
    id: '',
    amount: amount,
    description: description,
    category: 'Other',
    date: resolvedDate,
    type: type,
    source: source,
    rawText: rawText,
    importFingerprint:
        fingerprint ??
        TransactionValidator.fingerprint(
          date: resolvedDate,
          amount: amount,
          description: description,
          source: source,
        ),
  );
}

Map<String, dynamic> _stored(FinanceTransaction transaction) => {
  'source': transaction.source,
  'type': transaction.type,
  'amount': transaction.amount,
  'date': Timestamp.fromDate(transaction.date),
  'rawText': transaction.rawText,
  'importFingerprint': transaction.importFingerprint,
};

void main() {
  group('SMS raw-message duplicate compatibility', () {
    test('parser description changes retain the raw SMS identity', () {
      final oldParsed = _transaction(description: 'Debit transaction');
      final newParsed = _transaction(description: 'Uber ride to office');
      expect(oldParsed.importFingerprint, isNot(newParsed.importFingerprint));

      final storedIdentity = SmsTransactionIdentity.fromStoredData(
        _stored(oldParsed),
      )!;
      expect(
        SmsTransactionIdentity.matchesExisting(
          newParsed,
          fingerprints: {oldParsed.importFingerprint!},
          smsIdentities: {storedIdentity},
        ),
        isTrue,
      );
    });

    test('same fingerprint remains the primary duplicate check', () {
      final candidate = _transaction(rawText: 'different raw message');
      expect(
        SmsTransactionIdentity.matchesExisting(
          candidate,
          fingerprints: {candidate.importFingerprint!},
          smsIdentities: const {},
        ),
        isTrue,
      );
    });

    test('different raw SMS with same amount and date is not a duplicate', () {
      final stored = _transaction(rawText: 'Bank debit at a shop');
      final candidate = _transaction(rawText: 'Bank debit for a taxi');
      expect(
        SmsTransactionIdentity.matchesExisting(
          candidate,
          fingerprints: const {},
          smsIdentities: {SmsTransactionIdentity.fromTransaction(stored)!},
        ),
        isFalse,
      );
    });

    test('same description with different raw SMS is not a duplicate', () {
      final stored = _transaction(
        description: 'Debit transaction',
        rawText: 'PKR 2500 debited at Store A',
      );
      final candidate = _transaction(
        description: 'Debit transaction',
        rawText: 'PKR 2500 debited at Store B',
      );
      expect(
        SmsTransactionIdentity.matchesExisting(
          candidate,
          fingerprints: const {},
          smsIdentities: {SmsTransactionIdentity.fromTransaction(stored)!},
        ),
        isFalse,
      );
    });

    test(
      'transaction type, amount, and calendar date are part of identity',
      () {
        final stored = _transaction();
        final storedIdentity = SmsTransactionIdentity.fromTransaction(stored)!;
        for (final candidate in [
          _transaction(type: TransactionType.income),
          _transaction(amount: 2501),
          _transaction(date: DateTime(2026, 11, 16)),
        ]) {
          expect(
            SmsTransactionIdentity.matchesExisting(
              candidate,
              fingerprints: const {},
              smsIdentities: {storedIdentity},
            ),
            isFalse,
          );
        }
      },
    );

    test('date comparison uses the existing calendar-day semantics', () {
      final stored = _transaction(date: DateTime(2026, 11, 15, 9, 30));
      final sameDay = _transaction(date: DateTime(2026, 11, 15, 18, 45));
      expect(
        SmsTransactionIdentity.matchesExisting(
          sameDay,
          fingerprints: const {},
          smsIdentities: {SmsTransactionIdentity.fromTransaction(stored)!},
        ),
        isTrue,
      );
    });

    test('raw text comparison ignores case and whitespace differences', () {
      final stored = _transaction(
        rawText: 'PKR 2500 DEBITED FOR Uber   ride to office',
      );
      final candidate = _transaction(
        rawText: '  pkr 2500 debited for Uber ride to office  ',
        description: 'Different parser output',
      );
      expect(
        SmsTransactionIdentity.matchesExisting(
          candidate,
          fingerprints: const {},
          smsIdentities: {SmsTransactionIdentity.fromTransaction(stored)!},
        ),
        isTrue,
      );
    });

    test('historical records without rawText rely on fingerprint only', () {
      final historical = _transaction(rawText: '');
      final stored = _stored(historical)..remove('rawText');
      expect(SmsTransactionIdentity.fromStoredData(stored), isNull);

      final candidate = _transaction(rawText: 'newly available raw text');
      expect(
        SmsTransactionIdentity.matchesExisting(
          candidate,
          fingerprints: {candidate.importFingerprint!},
          smsIdentities: const {},
        ),
        isTrue,
      );
      expect(
        SmsTransactionIdentity.matchesExisting(
          candidate,
          fingerprints: const {},
          smsIdentities: const {},
        ),
        isFalse,
      );
    });

    test('secondary identity is limited to SMS transactions', () {
      final stored = _transaction();
      final csvCandidate = _transaction(source: TransactionSource.csv);
      expect(
        SmsTransactionIdentity.matchesExisting(
          csvCandidate,
          fingerprints: const {},
          smsIdentities: {SmsTransactionIdentity.fromTransaction(stored)!},
        ),
        isFalse,
      );
      expect(
        SmsTransactionIdentity.fromStoredData(
          _stored(stored)..['source'] = TransactionSource.csv,
        ),
        isNull,
      );
    });

    test('fingerprint format remains unchanged', () {
      final transaction = _transaction();
      expect(
        transaction.importFingerprint,
        '2026-11-15T00:00:00.000|2500.00|uber ride to office|sms',
      );
    });
  });
}
