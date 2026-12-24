class TransactionValidationResult {
  const TransactionValidationResult({
    this.amountError,
    this.descriptionError,
    this.categoryError,
    this.dateError,
  });

  final String? amountError;
  final String? descriptionError;
  final String? categoryError;
  final String? dateError;

  bool get isValid =>
      amountError == null &&
      descriptionError == null &&
      categoryError == null &&
      dateError == null;

  String? get firstError =>
      amountError ?? descriptionError ?? categoryError ?? dateError;
}

class TransactionValidator {
  static const _minYear = 2000;

  static double? parseAmount(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(',', '')
        .replaceAll('PKR', '')
        .replaceAll('Rs', '')
        .replaceAll('rs', '')
        .replaceAll('₨', '')
        .trim();

    if (cleaned.isEmpty) {
      return null;
    }

    return double.tryParse(cleaned);
  }

  static TransactionValidationResult validate({
    required String amountText,
    required String description,
    required String? category,
    required DateTime? date,
    bool requireCategory = true,
  }) {
    String? amountError;
    String? descriptionError;
    String? categoryError;
    String? dateError;

    final amount = parseAmount(amountText);
    if (amountText.trim().isEmpty) {
      amountError = 'Amount is required.';
    } else if (amount == null) {
      amountError = 'Please enter a valid amount.';
    } else if (!amount.isFinite) {
      amountError = 'Please enter a finite amount.';
    } else if (amount <= 0) {
      amountError = 'Amount must be greater than 0.';
    }

    if (description.trim().isEmpty) {
      descriptionError = 'Description is required.';
    }

    if (requireCategory && (category == null || category.trim().isEmpty)) {
      categoryError = 'Please select a category.';
    }

    if (date == null) {
      dateError = 'Please select a valid date.';
    } else {
      final now = DateTime.now();
      if (date.year < _minYear ||
          date.isAfter(now.add(const Duration(days: 365)))) {
        dateError = 'Please enter a valid date.';
      }
    }

    return TransactionValidationResult(
      amountError: amountError,
      descriptionError: descriptionError,
      categoryError: categoryError,
      dateError: dateError,
    );
  }

  static String fingerprint({
    required DateTime date,
    required double amount,
    required String description,
    required String source,
  }) {
    final day = DateTime(date.year, date.month, date.day).toIso8601String();
    final normalizedDescription = description.trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    return '$day|${amount.toStringAsFixed(2)}|$normalizedDescription|$source';
  }
}
