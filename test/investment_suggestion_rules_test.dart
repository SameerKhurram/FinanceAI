import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/utils/investment_financial_summary.dart';
import 'package:ai_finance_app/utils/investment_suggestion_rules.dart';
import 'package:flutter_test/flutter_test.dart';

InvestmentFinancialSummary _summary({
  double income = 1000,
  double expenses = 500,
  bool empty = false,
}) => InvestmentFinancialSummary(
  income: empty ? 0 : income,
  expenses: empty ? 0 : expenses,
  transactionCount: empty ? 0 : 1,
);

void main() {
  test('unknown or missing risk produces no risk-matched suggestions', () {
    for (final risk in [null, 'invalid']) {
      final result = InvestmentSuggestionRules.evaluate(
        riskPreference: risk,
        summary: _summary(),
      );
      expect(result.guidance, contains('Select your risk preference'));
      expect(result.suggestions, isEmpty);
    }
  });

  test('each risk returns two educational options with required details', () {
    const expected = {
      'low': ['Savings Accounts', 'Money Market Mutual Funds'],
      'medium': ['Diversified Mutual Funds', 'Government Securities'],
      'high': ['Equity Mutual Funds', 'Individual Stocks'],
    };
    for (final entry in expected.entries) {
      final result = InvestmentSuggestionRules.evaluate(
        riskPreference: entry.key,
        summary: _summary(),
      );
      expect(result.suggestions.map((item) => item.name), entry.value);
      for (final option in result.suggestions) {
        expect(option.about, isNotEmpty);
        expect(option.potentialBenefit, isNotEmpty);
        expect(option.mainRisk, isNotEmpty);
        expect(option.liquidity, isNotEmpty);
      }
      expect(
        result.guidance,
        contains('not a personal suitability assessment'),
      );
      expect(result.guidance, contains('full amount is available'));
    }
    final highOptions = InvestmentSuggestionRules.evaluate(
      riskPreference: 'high',
      summary: _summary(),
    ).suggestions;
    expect(
      highOptions.every((option) => option.mainRisk.contains('lose capital')),
      isTrue,
    );
  });

  test('empty history, deficit, and zero surplus suppress suggestions', () {
    final noHistory = InvestmentSuggestionRules.evaluate(
      riskPreference: 'low',
      summary: _summary(empty: true),
    );
    expect(noHistory.guidance, contains('Not enough financial information'));
    expect(noHistory.suggestions, isEmpty);

    final deficit = InvestmentSuggestionRules.evaluate(
      riskPreference: 'high',
      summary: _summary(income: 100, expenses: 200),
    );
    expect(deficit.guidance, contains('Review expenses'));
    expect(deficit.suggestions, isEmpty);

    final zero = InvestmentSuggestionRules.evaluate(
      riskPreference: 'medium',
      summary: _summary(income: 100, expenses: 100),
    );
    expect(zero.guidance, contains('building savings'));
    expect(zero.suggestions, isEmpty);
  });

  test(
    'disclaimer and reminder contain no numeric returns or investment amount',
    () {
      expect(
        InvestmentSuggestionRules.disclaimer,
        contains('does not guarantee returns'),
      );
      expect(InvestmentSuggestionRules.disclaimer, isNot(contains('%')));
      expect(
        InvestmentSuggestionRules.planningReminder,
        contains('emergency savings'),
      );
      final allText = [
        for (final risk in ['low', 'medium', 'high'])
          ...InvestmentSuggestionRules.evaluate(
            riskPreference: risk,
            summary: _summary(),
          ).suggestions.expand(
            (suggestion) => [
              suggestion.about,
              suggestion.potentialBenefit,
              suggestion.mainRisk,
              suggestion.liquidity,
            ],
          ),
      ].join(' ');
      expect(allText, isNot(contains('%')));
      expect(allText, isNot(contains('PKR')));
    },
  );

  test('financial summary used by rules remains type-separated', () {
    final summary = InvestmentFinancialSummary.fromTransactions([
      FinanceTransaction(
        id: 'income',
        amount: 2000,
        description: 'Salary',
        category: 'Other',
        date: DateTime(2026, 11, 2),
        type: TransactionType.income,
      ),
      FinanceTransaction(
        id: 'expense',
        amount: 1000,
        description: 'Expense',
        category: 'Education',
        date: DateTime(2026, 11, 3),
        type: TransactionType.expense,
      ),
    ], referenceDate: DateTime(2026, 11, 15));
    expect(summary.income, 2000);
    expect(summary.expenses, 1000);
    expect(summary.surplus, 1000);
  });
}
