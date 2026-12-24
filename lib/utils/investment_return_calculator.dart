import 'dart:math' as math;

class InvestmentReturnResult {
  const InvestmentReturnResult({
    required this.futureValue,
    required this.profitOrLoss,
  });

  final double futureValue;
  final double profitOrLoss;
}

class InvestmentReturnCalculator {
  static const minimumAmount = 1.0;
  static const maximumAmount = 100000000.0;
  static const minimumAnnualReturnPercent = -100.0;
  static const maximumAnnualReturnPercent = 100.0;
  static const minimumYears = 1;
  static const maximumYears = 50;

  static String? validateAmount(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Investment amount is required.';
    }
    final amount = _parseNumber(value, allowCommas: true);
    if (amount == null || !amount.isFinite) {
      return 'Enter a valid finite amount.';
    }
    if (amount < minimumAmount) {
      return 'Amount must be at least PKR 1.';
    }
    if (amount > maximumAmount) {
      return 'Amount cannot exceed PKR 100,000,000.';
    }
    return null;
  }

  static String? validateAnnualReturn(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Assumed annual return is required.';
    }
    final rate = _parseNumber(value);
    if (rate == null || !rate.isFinite) {
      return 'Enter a valid finite annual return.';
    }
    if (rate < minimumAnnualReturnPercent ||
        rate > maximumAnnualReturnPercent) {
      return 'Annual return must be between -100% and 100%.';
    }
    return null;
  }

  static String? validateDuration(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Investment duration is required.';
    }
    final years = int.tryParse(value.trim());
    if (years == null) {
      return 'Enter a whole number of years.';
    }
    if (years < minimumYears || years > maximumYears) {
      return 'Duration must be between 1 and 50 years.';
    }
    return null;
  }

  static InvestmentReturnResult calculate({
    required double amount,
    required double annualReturnPercent,
    required int years,
  }) {
    if (!amount.isFinite || amount < minimumAmount || amount > maximumAmount) {
      throw ArgumentError.value(amount, 'amount', 'Amount is outside limits.');
    }
    if (!annualReturnPercent.isFinite ||
        annualReturnPercent < minimumAnnualReturnPercent ||
        annualReturnPercent > maximumAnnualReturnPercent) {
      throw ArgumentError.value(
        annualReturnPercent,
        'annualReturnPercent',
        'Annual return is outside limits.',
      );
    }
    if (years < minimumYears || years > maximumYears) {
      throw ArgumentError.value(years, 'years', 'Duration is outside limits.');
    }

    final futureValue =
        amount * math.pow(1 + annualReturnPercent / 100, years).toDouble();
    final profitOrLoss = futureValue - amount;
    if (!futureValue.isFinite || !profitOrLoss.isFinite) {
      throw StateError('The calculation result is outside supported limits.');
    }
    return InvestmentReturnResult(
      futureValue: futureValue,
      profitOrLoss: profitOrLoss,
    );
  }

  static double? _parseNumber(String value, {bool allowCommas = false}) {
    final normalized = allowCommas ? value.replaceAll(',', '') : value;
    return double.tryParse(normalized.trim());
  }
}
