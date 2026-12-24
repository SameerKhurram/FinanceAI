import 'package:flutter/services.dart';

/// Keeps money inputs editable while accepting only non-negative amounts with
/// up to two decimal places. Invalid edits are rejected instead of rewritten.
class MoneyInputFormatter extends TextInputFormatter {
  const MoneyInputFormatter();

  static final RegExp _validAmount = RegExp(r'^\d*(?:\.\d{0,2})?$');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => _validAmount.hasMatch(newValue.text) ? newValue : oldValue;
}
