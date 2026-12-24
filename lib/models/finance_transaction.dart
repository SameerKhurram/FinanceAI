import 'package:cloud_firestore/cloud_firestore.dart';

class FinanceTransaction {
  const FinanceTransaction({
    required this.id,
    required this.amount,
    required this.description,
    required this.category,
    required this.date,
    required this.type,
    this.source = TransactionSource.manual,
    this.categorySource = CategorySource.user,
    this.merchant,
    this.rawText,
    this.importFingerprint,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final double amount;
  final String description;
  final String category;
  final DateTime date;
  final String type;
  final String source;
  final String categorySource;
  final String? merchant;
  final String? rawText;
  final String? importFingerprint;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isExpense => type == TransactionType.expense;
  bool get isIncome => type == TransactionType.income;

  FinanceTransaction copyWith({
    String? id,
    double? amount,
    String? description,
    String? category,
    DateTime? date,
    String? type,
    String? source,
    String? categorySource,
    String? merchant,
    String? rawText,
    String? importFingerprint,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return FinanceTransaction(
      id: id ?? this.id,
      amount: amount ?? this.amount,
      description: description ?? this.description,
      category: category ?? this.category,
      date: date ?? this.date,
      type: type ?? this.type,
      source: source ?? this.source,
      categorySource: categorySource ?? this.categorySource,
      merchant: merchant ?? this.merchant,
      rawText: rawText ?? this.rawText,
      importFingerprint: importFingerprint ?? this.importFingerprint,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory FinanceTransaction.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    return FinanceTransaction.fromMap(snapshot.id, snapshot.data() ?? {});
  }

  factory FinanceTransaction.fromMap(String id, Map<String, dynamic> data) {
    return FinanceTransaction(
      id: id,
      amount: _parseAmount(data['amount']),
      description: data['description'] as String? ?? '',
      category: data['category'] as String? ?? 'Uncategorized',
      date: _parseDate(data['date']) ?? DateTime.now(),
      type: data['type'] as String? ?? TransactionType.expense,
      source: data['source'] as String? ?? TransactionSource.manual,
      categorySource: data['categorySource'] as String? ?? CategorySource.user,
      merchant: data['merchant'] as String?,
      rawText: data['rawText'] as String?,
      importFingerprint: data['importFingerprint'] as String?,
      createdAt: _parseDate(data['createdAt']),
      updatedAt: _parseDate(data['updatedAt']),
    );
  }

  Map<String, dynamic> toCreateMap() {
    return {
      'amount': amount,
      'description': description,
      'category': category,
      'date': Timestamp.fromDate(date),
      'type': type,
      'source': source,
      'categorySource': categorySource,
      'merchant': merchant,
      'rawText': rawText,
      'importFingerprint': importFingerprint,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
  }

  Map<String, dynamic> toUpdateMap() {
    return {
      'amount': amount,
      'description': description,
      'category': category,
      'date': Timestamp.fromDate(date),
      'type': type,
      'source': source,
      'categorySource': categorySource,
      'merchant': merchant,
      'rawText': rawText,
      'importFingerprint': importFingerprint,
      'updatedAt': FieldValue.serverTimestamp(),
    };
  }

  static double _parseAmount(Object? value) {
    if (value is num) {
      return value.toDouble();
    }
    if (value is String) {
      return double.tryParse(value) ?? 0;
    }
    return 0;
  }

  static DateTime? _parseDate(Object? value) {
    if (value is Timestamp) {
      return value.toDate();
    }
    if (value is DateTime) {
      return value;
    }
    if (value is String) {
      return DateTime.tryParse(value);
    }
    return null;
  }
}

class TransactionType {
  static const expense = 'expense';
  static const income = 'income';

  static bool isValid(String type) => type == expense || type == income;
}

class TransactionSource {
  static const manual = 'manual';
  static const csv = 'csv';
  static const sms = 'sms';
}

class CategorySource {
  static const user = 'user';
  static const pending = 'pending';
  static const ai = 'ai';
  static const userCorrected = 'user_corrected';
}
