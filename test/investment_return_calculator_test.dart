import 'package:ai_finance_app/utils/investment_return_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('calculates 100000 at 10% for three years', () {
    final result = InvestmentReturnCalculator.calculate(
      amount: 100000,
      annualReturnPercent: 10,
      years: 3,
    );
    expect(result.futureValue, closeTo(133100, 1e-8));
    expect(result.profitOrLoss, closeTo(33100, 1e-8));
  });

  test('zero annual return preserves the amount', () {
    final result = InvestmentReturnCalculator.calculate(
      amount: 25000,
      annualReturnPercent: 0,
      years: 4,
    );
    expect(result.futureValue, 25000);
    expect(result.profitOrLoss, 0);
  });

  test('negative return can show a hypothetical loss', () {
    final result = InvestmentReturnCalculator.calculate(
      amount: 10000,
      annualReturnPercent: -10,
      years: 2,
    );
    expect(result.futureValue, closeTo(8100, 1e-10));
    expect(result.profitOrLoss, closeTo(-1900, 1e-10));
  });

  test('minus one hundred percent return represents total loss', () {
    final result = InvestmentReturnCalculator.calculate(
      amount: 1000,
      annualReturnPercent: -100,
      years: 1,
    );
    expect(result.futureValue, 0);
    expect(result.profitOrLoss, -1000);
  });

  test('supports a decimal annual return', () {
    final result = InvestmentReturnCalculator.calculate(
      amount: 1000,
      annualReturnPercent: 2.5,
      years: 1,
    );
    expect(result.futureValue, 1025);
    expect(result.profitOrLoss, 25);
  });

  test('amount validation handles empty, invalid, zero, and limits', () {
    expect(InvestmentReturnCalculator.validateAmount(''), isNotNull);
    expect(
      InvestmentReturnCalculator.validateAmount('not a number'),
      isNotNull,
    );
    expect(InvestmentReturnCalculator.validateAmount('NaN'), isNotNull);
    expect(InvestmentReturnCalculator.validateAmount('Infinity'), isNotNull);
    expect(InvestmentReturnCalculator.validateAmount('0.99'), isNotNull);
    expect(InvestmentReturnCalculator.validateAmount('100000001'), isNotNull);
    expect(InvestmentReturnCalculator.validateAmount('1'), isNull);
    expect(InvestmentReturnCalculator.validateAmount('100,000,000'), isNull);
  });

  test('annual return validation handles empty, invalid, and limits', () {
    expect(InvestmentReturnCalculator.validateAnnualReturn(''), isNotNull);
    expect(
      InvestmentReturnCalculator.validateAnnualReturn('not a rate'),
      isNotNull,
    );
    expect(InvestmentReturnCalculator.validateAnnualReturn('NaN'), isNotNull);
    expect(
      InvestmentReturnCalculator.validateAnnualReturn('Infinity'),
      isNotNull,
    );
    expect(InvestmentReturnCalculator.validateAnnualReturn('-100'), isNull);
    expect(InvestmentReturnCalculator.validateAnnualReturn('100'), isNull);
    expect(
      InvestmentReturnCalculator.validateAnnualReturn('-100.01'),
      isNotNull,
    );
    expect(
      InvestmentReturnCalculator.validateAnnualReturn('100.01'),
      isNotNull,
    );
    expect(InvestmentReturnCalculator.validateAnnualReturn('2.5'), isNull);
  });

  test('duration validation requires whole years within limits', () {
    expect(InvestmentReturnCalculator.validateDuration(''), isNotNull);
    expect(InvestmentReturnCalculator.validateDuration('1.5'), isNotNull);
    expect(InvestmentReturnCalculator.validateDuration('NaN'), isNotNull);
    expect(InvestmentReturnCalculator.validateDuration('0'), isNotNull);
    expect(InvestmentReturnCalculator.validateDuration('51'), isNotNull);
    expect(InvestmentReturnCalculator.validateDuration('1'), isNull);
    expect(InvestmentReturnCalculator.validateDuration('50'), isNull);
  });

  test('maximum valid inputs calculate a finite result', () {
    final result = InvestmentReturnCalculator.calculate(
      amount: InvestmentReturnCalculator.maximumAmount,
      annualReturnPercent:
          InvestmentReturnCalculator.maximumAnnualReturnPercent,
      years: InvestmentReturnCalculator.maximumYears,
    );
    expect(result.futureValue.isFinite, isTrue);
    expect(result.profitOrLoss.isFinite, isTrue);
  });

  test('rejects non-finite and out-of-range calculation inputs', () {
    expect(
      () => InvestmentReturnCalculator.calculate(
        amount: double.infinity,
        annualReturnPercent: 10,
        years: 3,
      ),
      throwsArgumentError,
    );
    expect(
      () => InvestmentReturnCalculator.calculate(
        amount: 1000,
        annualReturnPercent: double.nan,
        years: 3,
      ),
      throwsArgumentError,
    );
    expect(
      () => InvestmentReturnCalculator.calculate(
        amount: 100000001,
        annualReturnPercent: 100,
        years: 50,
      ),
      throwsArgumentError,
    );
  });
}
