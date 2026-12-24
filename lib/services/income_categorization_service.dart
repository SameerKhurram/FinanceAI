/// Categorizes Income descriptions using conservative, local phrase rules.
///
/// This service is pure Dart: it performs no network, backend, Firebase, or ML
/// operations. Unclear or conflicting descriptions resolve to `Other`.
class IncomeCategorizationService {
  static const _rules = <String, List<String>>{
    'Salary': ['salary', 'payroll', 'wages'],
    'Freelance': [
      'freelance',
      'freelancing',
      'client payment',
      'project fee',
      'contract work',
    ],
    'Business': [
      'business sales',
      'sales proceeds',
      'customer payment',
      'business revenue',
    ],
    'Investment': [
      'dividend',
      'dividends',
      'interest earned',
      'investment return',
      'capital gains',
    ],
    'Bonus': [
      'bonus',
      'performance bonus',
      'annual bonus',
      'incentive payment',
    ],
  };

  static final _otherSignals = [
    RegExp(r'\bgift\b', caseSensitive: false),
    RegExp(r'\brefund\b', caseSensitive: false),
  ];

  static final _categoryPatterns = _rules.map(
    (category, phrases) => MapEntry(
      category,
      phrases.map(_phrasePattern).toList(growable: false),
    ),
  );

  String categorize(String? description) {
    if (description == null || description.trim().isEmpty) return 'Other';
    final text = description.trim();
    if (_otherSignals.any((pattern) => pattern.hasMatch(text))) return 'Other';

    final matches = _categoryPatterns.entries
        .where((entry) => entry.value.any((pattern) => pattern.hasMatch(text)))
        .map((entry) => entry.key)
        .toSet();
    return matches.length == 1 ? matches.single : 'Other';
  }

  static RegExp _phrasePattern(String phrase) => RegExp(
    '\\b${phrase.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+')}\\b',
    caseSensitive: false,
  );
}
