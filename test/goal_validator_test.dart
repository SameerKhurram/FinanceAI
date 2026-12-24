import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/utils/goal_validator.dart';

void main() {
  final today = DateTime(2026, 11, 7);
  test('name required and whitespace rejected', () {
    expect(GoalValidator.validateName(null), isNotNull);
    expect(GoalValidator.validateName('  '), isNotNull);
    expect(GoalValidator.validateName('Travel'), isNull);
  });
  test(
    'target must be positive finite and saved amount nonnegative finite',
    () {
      for (final value in ['0', '-1', 'NaN', 'Infinity', '1e999', 'bad']) {
        expect(
          GoalValidator.validateAmount(value, allowZero: false),
          isNotNull,
        );
      }
      for (final value in ['-1', 'NaN', 'Infinity', '1e999', 'bad']) {
        expect(GoalValidator.validateAmount(value, allowZero: true), isNotNull);
      }
      expect(GoalValidator.validateAmount('0', allowZero: true), isNull);
      expect(GoalValidator.validateAmount('150', allowZero: true), isNull);
      expect(
        GoalValidator.validateAmount('PKR 1,500', allowZero: false),
        isNull,
      );
    },
  );
  test(
    'creation target date must be today or future; edit preserves existing overdue date',
    () {
      expect(
        GoalValidator.validateTargetDate(
          DateTime(2026, 11, 6),
          today: today,
          creating: true,
        ),
        isNotNull,
      );
      expect(
        GoalValidator.validateTargetDate(today, today: today, creating: true),
        isNull,
      );
      expect(
        GoalValidator.validateTargetDate(
          DateTime(2027, 1, 1),
          today: today,
          creating: true,
        ),
        isNull,
      );
      expect(
        GoalValidator.validateTargetDate(
          DateTime(2026, 1, 1),
          today: today,
          creating: false,
        ),
        isNull,
      );
      expect(
        GoalValidator.validateTargetDate(null, today: today, creating: true),
        isNotNull,
      );
    },
  );
}
