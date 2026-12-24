class GoalValidator {
  static String? validateName(String? value) =>
      value == null || value.trim().isEmpty ? 'Goal name is required.' : null;

  static String? validateAmount(String? value, {required bool allowZero}) {
    if (value == null || value.trim().isEmpty) return 'Amount is required.';
    final amount = double.tryParse(
      value
          .trim()
          .replaceAll(',', '')
          .replaceAll(RegExp(r'PKR|RS|₨', caseSensitive: false), '')
          .trim(),
    );
    if (amount == null || !amount.isFinite) {
      return 'Enter a valid amount.';
    }
    if (allowZero ? amount < 0 : amount <= 0) {
      return allowZero
          ? 'Amount cannot be negative.'
          : 'Target amount must be greater than zero.';
    }
    return null;
  }

  static String? validateTargetDate(
    DateTime? date, {
    required DateTime today,
    required bool creating,
  }) {
    if (date == null) return 'Please select a target date.';
    final selected = DateTime(date.year, date.month, date.day);
    final current = DateTime(today.year, today.month, today.day);
    if (creating && selected.isBefore(current)) {
      return 'Target date must be today or later.';
    }
    return null;
  }

  static double parseAmount(String raw) => double.parse(
    raw
        .trim()
        .replaceAll(',', '')
        .replaceAll(RegExp(r'PKR|RS|₨', caseSensitive: false), '')
        .trim(),
  );
}
