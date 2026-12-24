import '../models/expense_category.dart';
import 'transaction_validator.dart';

class BudgetValidator {
  static const minYear = 2000;
  static const maxYear = 2100;

  static List<String> get selectableCategories => ExpenseCategories
      .selectableNames
      .where((name) => name != ExpenseCategories.uncategorized)
      .toList(growable: false);

  static String? validateLimit(String? text) {
    if (text == null || text.trim().isEmpty) {
      return 'Budget limit is required.';
    }
    final amount = TransactionValidator.parseAmount(text);
    if (amount == null || !amount.isFinite) {
      return 'Please enter a valid budget limit.';
    }
    if (amount <= 0) return 'Budget limit must be greater than zero.';
    return null;
  }

  static String? validate({
    required String? category,
    required double limit,
    required int month,
    required int year,
    bool allowLegacy = false,
  }) {
    if (!selectableCategories.contains(category) &&
        !(allowLegacy && const ['Education', 'Transfer', 'Uncategorized'].contains(category))) {
      return 'Please select a valid budget category.';
    }
    if (!limit.isFinite || limit <= 0) {
      return 'Enter a valid amount.';
    }
    if (month < 1 || month > 12 || year < minYear || year > maxYear) {
      return 'Please select a month between January $minYear and December $maxYear.';
    }
    return null;
  }
}
