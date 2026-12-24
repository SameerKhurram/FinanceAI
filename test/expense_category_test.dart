import 'package:ai_finance_app/models/expense_category.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('selectable names are exactly the final seven expense categories', () {
    expect(ExpenseCategories.selectableNames, [
      'Food',
      'Travel',
      'Shopping',
      'Bills',
      'Health',
      'Entertainment',
      'Other',
    ]);
  });

  test('normalizes final and legacy category names without remapping legacy values', () {
    for (final name in [
      ...ExpenseCategories.selectableNames,
      'Education',
      'Transfer',
      ExpenseCategories.uncategorized,
    ]) {
      expect(ExpenseCategories.normalize(name), name);
    }
    expect(ExpenseCategories.normalize('  eDuCaTiOn '), 'Education');
    expect(ExpenseCategories.normalize(' transfer '), 'Transfer');
  });

  test('byName resolves final and legacy categories case-insensitively', () {
    for (final name in [
      ...ExpenseCategories.selectableNames,
      'Education',
      'Transfer',
      ExpenseCategories.uncategorized,
    ]) {
      expect(ExpenseCategories.byName(name).name, name);
      expect(ExpenseCategories.byName(name.toLowerCase()).name, name);
    }
  });

  test('null, blank, and unknown values safely fall back to Uncategorized', () {
    expect(ExpenseCategories.normalize(null), 'Uncategorized');
    expect(ExpenseCategories.normalize('  '), 'Uncategorized');
    expect(ExpenseCategories.normalize('Unknown category'), 'Uncategorized');
    expect(ExpenseCategories.byName('Unknown category').name, 'Uncategorized');
  });
}
