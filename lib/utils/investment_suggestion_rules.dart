import 'investment_financial_summary.dart';

class InvestmentSuggestion {
  const InvestmentSuggestion({
    required this.name,
    required this.about,
    required this.potentialBenefit,
    required this.mainRisk,
    required this.liquidity,
  });

  final String name;
  final String about;
  final String potentialBenefit;
  final String mainRisk;
  final String liquidity;
}

class InvestmentSuggestionResult {
  const InvestmentSuggestionResult({
    required this.guidance,
    this.suggestions = const [],
  });

  final String guidance;
  final List<InvestmentSuggestion> suggestions;
}

class InvestmentSuggestionRules {
  static const disclaimer =
      'Investment information is educational and does not guarantee returns.';
  static const planningReminder =
      'Consider emergency savings, upcoming goals, and existing financial commitments before investing.';

  static InvestmentSuggestionResult evaluate({
    required String? riskPreference,
    required InvestmentFinancialSummary summary,
  }) {
    if (summary.isEmpty) {
      return const InvestmentSuggestionResult(
        guidance:
            'Not enough financial information yet. Add transactions to see your monthly financial overview.',
      );
    }
    if (summary.surplus < 0) {
      return const InvestmentSuggestionResult(
        guidance:
            'Your recorded expenses are higher than income this month. Review expenses and focus on financial stability before exploring investments.',
      );
    }
    if (summary.surplus == 0) {
      return const InvestmentSuggestionResult(
        guidance:
            'Income and expenses are currently balanced. Consider financial planning and building savings before exploring investments.',
      );
    }
    if (!_validRiskPreference(riskPreference)) {
      return const InvestmentSuggestionResult(
        guidance: 'Select your risk preference to explore investment options.',
      );
    }

    final suggestions = switch (riskPreference) {
      'low' => const [
        InvestmentSuggestion(
          name: 'Savings Accounts',
          about:
              'A bank account that may pay interest or profit on deposited money.',
          potentialBenefit: 'Usually provides convenient access to funds.',
          mainRisk:
              'Returns may not keep up with inflation; terms and deposit protection vary.',
          liquidity:
              'Access and withdrawal limits depend on account conditions.',
        ),
        InvestmentSuggestion(
          name: 'Money Market Mutual Funds',
          about:
              'A mutual fund that invests mainly in short-term money-market instruments.',
          potentialBenefit:
              'Can offer diversified exposure to short-term instruments.',
          mainRisk: 'Returns vary and the investment value is not guaranteed.',
          liquidity: 'Redemption time, fees, and access depend on the fund.',
        ),
      ],
      'medium' => const [
        InvestmentSuggestion(
          name: 'Diversified Mutual Funds',
          about:
              'A fund that spreads investments across multiple assets or companies.',
          potentialBenefit:
              'Diversification can reduce reliance on a single investment.',
          mainRisk: 'Fund value can fall, and fees and holdings vary.',
          liquidity:
              'Value changes over time; redemption terms depend on the fund.',
        ),
        InvestmentSuggestion(
          name: 'Government Securities',
          about:
              'Debt instruments issued by a government, with terms set for each issue.',
          potentialBenefit:
              'Can provide scheduled payments under the instrument terms.',
          mainRisk:
              'Risk, payments, and value depend on the specific instrument and issuer.',
          liquidity:
              'Maturity and early access depend on the instrument and market.',
        ),
      ],
      'high' => const [
        InvestmentSuggestion(
          name: 'Equity Mutual Funds',
          about: 'A fund that invests in shares of multiple companies.',
          potentialBenefit:
              'Provides access to a group of shares through one fund.',
          mainRisk: 'Fund value can change sharply and you may lose capital.',
          liquidity:
              'Consider a longer horizon; redemption terms depend on the fund.',
        ),
        InvestmentSuggestion(
          name: 'Individual Stocks',
          about: 'Shares represent ownership in an individual listed company.',
          potentialBenefit:
              'Lets investors choose exposure to specific companies.',
          mainRisk: 'Prices can fall substantially and you may lose capital.',
          liquidity:
              'Selling depends on market availability and trading conditions.',
        ),
      ],
      _ => const <InvestmentSuggestion>[],
    };
    return InvestmentSuggestionResult(
      guidance:
          'These educational categories are not a personal suitability assessment. A positive monthly surplus does not mean the full amount is available to invest.',
      suggestions: suggestions,
    );
  }

  static bool _validRiskPreference(String? value) =>
      value != null && {'low', 'medium', 'high'}.contains(value);
}
