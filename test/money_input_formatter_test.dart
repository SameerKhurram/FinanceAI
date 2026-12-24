import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/utils/money_input_formatter.dart';

void main() {
  const formatter = MoneyInputFormatter();

  test('allows valid money text and intermediate editing states', () {
    for (final text in ['', '500', '1500.50', '0.75', '500.']) {
      final result = formatter.formatEditUpdate(
        const TextEditingValue(text: '5'),
        TextEditingValue(text: text),
      );
      expect(result.text, text);
    }
  });

  test('rejects invalid edits without converting the entered amount', () {
    for (final text in [
      'abc',
      '500abc',
      '-500',
      '500.50.20',
      r'@#$%',
      '1.234',
    ]) {
      final oldValue = const TextEditingValue(text: '500');
      final result = formatter.formatEditUpdate(
        oldValue,
        TextEditingValue(text: text),
      );
      expect(result, oldValue, reason: 'Rejected $text');
    }
  });
}
