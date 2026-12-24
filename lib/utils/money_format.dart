import 'package:intl/intl.dart';

final NumberFormat _pkrFormat = NumberFormat.decimalPattern();

String formatPkr(double amount) {
  final formatted = _pkrFormat.format(amount.abs());
  final sign = amount < 0 ? '-' : '';
  return '${sign}PKR $formatted';
}
