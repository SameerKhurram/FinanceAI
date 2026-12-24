import 'package:ai_finance_app/services/income_categorization_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final service = IncomeCategorizationService();

  group('final Income category rules', () {
    for (final entry in <String, List<String>>{
      'Salary': ['monthly salary credited', 'payroll received', 'wages deposited'],
      'Freelance': [
        'freelance client payment',
        'freelancing work',
        'client payment received',
        'project fee credited',
        'contract work income',
      ],
      'Business': [
        'business sales received',
        'sales proceeds credited',
        'customer payment received',
        'business revenue',
      ],
      'Investment': [
        'dividend received',
        'dividends credited',
        'interest earned',
        'investment return',
        'capital gains received',
      ],
      'Bonus': [
        'bonus received',
        'performance bonus received',
        'annual bonus',
        'incentive payment',
      ],
    }.entries) {
      for (final description in entry.value) {
        test('"$description" -> ${entry.key}', () {
          expect(service.categorize(description), entry.key);
        });
      }
    }
  });

  test('gift, refund, generic credits, and unmatched text resolve to Other', () {
    for (final description in [
      'Birthday gift received',
      'Refund received from store',
      'Payment received',
      'Money credited',
      'Transfer',
      'Miscellaneous deposit',
    ]) {
      expect(service.categorize(description), 'Other', reason: description);
    }
  });

  test('null and blank descriptions resolve to Other', () {
    expect(service.categorize(null), 'Other');
    expect(service.categorize(''), 'Other');
    expect(service.categorize('   '), 'Other');
  });

  test('matching is case-insensitive and accepts phrase whitespace', () {
    expect(service.categorize('MONTHLY SALARY credited'), 'Salary');
    expect(service.categorize('CLIENT   PAYMENT received'), 'Freelance');
  });

  test('whole-word matching avoids false substring matches', () {
    expect(service.categorize('salaryman credited'), 'Other');
    expect(service.categorize('bonusesque income'), 'Other');
    expect(service.categorize('dividendary'), 'Other');
  });

  test('conflicting strong category signals resolve to Other', () {
    expect(service.categorize('salary and freelance client payment'), 'Other');
    expect(service.categorize('business sales and dividend received'), 'Other');
    expect(service.categorize('annual bonus refund from store'), 'Other');
  });

  test('service only returns the six final Income categories', () {
    const finalCategories = {
      'Salary', 'Freelance', 'Business', 'Investment', 'Bonus', 'Other',
    };
    for (final description in [
      'salary', 'freelance', 'business sales', 'dividends', 'bonus',
      'gift', 'refund', 'unknown',
    ]) {
      expect(finalCategories, contains(service.categorize(description)));
    }
  });
}
