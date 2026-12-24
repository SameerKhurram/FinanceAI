import '../../models/finance_transaction.dart';
import '../../utils/transaction_validator.dart';
import '../income_categorization_service.dart';

class DeviceSmsMessage {
  const DeviceSmsMessage({required this.body, this.address, this.receivedAt});

  final String body;
  final String? address;
  final DateTime? receivedAt;
}

class ParsedSmsTransaction {
  static final _incomeCategorizer = IncomeCategorizationService();
  static final _genericIncomeDescription = RegExp(
    r'^(?:bank transaction|income transaction|received from .+|payment received|money credited|credited to account|deposit received)$',
    caseSensitive: false,
  );
  const ParsedSmsTransaction({
    required this.rawMessage,
    required this.isFinancial,
    this.amount,
    this.date,
    this.description,
    this.type,
    this.validationError,
  });

  final DeviceSmsMessage rawMessage;
  final bool isFinancial;
  final double? amount;
  final DateTime? date;
  final String? description;
  final String? type;
  final String? validationError;

  bool get isValid =>
      isFinancial &&
      amount != null &&
      amount! > 0 &&
      (description ?? '').trim().isNotEmpty &&
      date != null &&
      type != null &&
      TransactionType.isValid(type!) &&
      validationError == null;

  FinanceTransaction toTransaction() {
    if (!isValid) {
      throw StateError('Invalid SMS transaction cannot be imported.');
    }
    final resolvedDescription = (description ?? rawMessage.body).trim();
    final category = type == TransactionType.income
        ? _incomeCategory(resolvedDescription, rawMessage.body)
        : 'Other';
    final resolvedDate = date ?? rawMessage.receivedAt ?? DateTime.now();
    final resolvedAmount = amount ?? 0;

    return FinanceTransaction(
      id: '',
      amount: resolvedAmount,
      description: resolvedDescription,
      category: category,
      date: resolvedDate,
      type: type!,
      source: TransactionSource.sms,
      categorySource: CategorySource.pending,
      merchant: rawMessage.address,
      rawText: rawMessage.body,
      importFingerprint: TransactionValidator.fingerprint(
        date: resolvedDate,
        amount: resolvedAmount,
        description: resolvedDescription,
        source: TransactionSource.sms,
      ),
    );
  }

  static String _incomeCategory(String description, String rawText) {
    final parsedResult = _incomeCategorizer.categorize(description);
    if (parsedResult != 'Other' ||
        !_genericIncomeDescription.hasMatch(description.trim())) {
      return parsedResult;
    }
    return _incomeCategorizer.categorize(rawText);
  }
}

abstract class SmsTransactionParser {
  ParsedSmsTransaction parse(DeviceSmsMessage message);
}
