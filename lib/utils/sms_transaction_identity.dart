import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/finance_transaction.dart';

/// Builds a secondary SMS identity that survives description parser changes.
/// The persisted fingerprint remains the primary duplicate identifier.
class SmsTransactionIdentity {
  const SmsTransactionIdentity._();

  static String? fromTransaction(FinanceTransaction transaction) {
    if (transaction.source != TransactionSource.sms) return null;
    return _build(
      rawText: transaction.rawText,
      type: transaction.type,
      amount: transaction.amount,
      date: transaction.date,
    );
  }

  /// Keeps the existing fingerprint as the primary match. The raw-message
  /// identity is only a secondary SMS check.
  static bool matchesExisting(
    FinanceTransaction candidate, {
    required Set<String> fingerprints,
    required Set<String> smsIdentities,
  }) {
    final fingerprint = candidate.importFingerprint;
    if (fingerprint != null && fingerprints.contains(fingerprint)) return true;
    final identity = fromTransaction(candidate);
    return identity != null && smsIdentities.contains(identity);
  }

  static String? fromStoredData(Map<String, dynamic> data) {
    if (data['source'] != TransactionSource.sms) return null;
    final type = data['type'];
    final amount = data['amount'];
    final date = _parseDate(data['date']);
    if (type is! String ||
        !TransactionType.isValid(type) ||
        amount is! num ||
        !amount.toDouble().isFinite ||
        date == null) {
      return null;
    }
    final rawText = data['rawText'];
    return _build(
      rawText: rawText is String ? rawText : null,
      type: type,
      amount: amount.toDouble(),
      date: date,
    );
  }

  static String? _build({
    required String? rawText,
    required String type,
    required double amount,
    required DateTime date,
  }) {
    final normalizedText = rawText
        ?.trim()
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();
    if (normalizedText == null ||
        normalizedText.isEmpty ||
        !amount.isFinite ||
        amount <= 0) {
      return null;
    }

    // Match the existing fingerprint's calendar-day semantics.
    final day = DateTime(date.year, date.month, date.day).toIso8601String();
    return jsonEncode([normalizedText, type, amount.toStringAsFixed(2), day]);
  }

  static DateTime? _parseDate(Object? value) {
    if (value is DateTime) return value;
    if (value is Timestamp) return value.toDate();
    if (value is String) return DateTime.tryParse(value);
    return null;
  }
}
