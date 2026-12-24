import 'transaction_validator.dart';

class ContributionValidator {
  static String? amount(String? text) {
    final value = TransactionValidator.parseAmount(text ?? '');
    if (value == null || !value.isFinite || value <= 0) {
      return 'Enter a finite amount greater than zero.';
    }
    return null;
  }

  static String? date(DateTime? value, DateTime today) {
    if (value == null) return 'Select a contribution date.';
    final day = DateTime(value.year, value.month, value.day);
    final now = DateTime(today.year, today.month, today.day);
    if (day.isAfter(now)) return 'Contribution date cannot be in the future.';
    return null;
  }
}
