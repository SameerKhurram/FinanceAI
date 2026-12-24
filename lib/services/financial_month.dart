/// A calendar month in the device's local time zone.
class FinancialMonth {
  const FinancialMonth._(this.year, this.month);
  final int year;
  final int month;
  static const maxLookback = 12;

  factory FinancialMonth.current(DateTime reference) {
    final local = reference.toLocal();
    return FinancialMonth._(local.year, local.month);
  }

  int get index => year * 12 + month - 1;
  String get key => '$year-${month.toString().padLeft(2, '0')}';
  DateTime get referenceDate => DateTime(year, month, 15, 12);
  String get label => '${names[month - 1]} $year';
  static const names = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static FinancialMonth? resolve(String token, DateTime reference) {
    final current = FinancialMonth.current(reference);
    final previous = DateTime(current.year, current.month - 1);
    final value = token == 'current_month' || token == 'unspecified'
        ? current
        : token == 'previous_month'
        ? FinancialMonth._(previous.year, previous.month)
        : _parse(token);
    if (value == null ||
        value.index > current.index ||
        current.index - value.index > maxLookback) {
      return null;
    }
    return value;
  }

  static FinancialMonth? _parse(String value) {
    final match = RegExp(r'^(\d{4})-(0[1-9]|1[0-2])$').firstMatch(value);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    return year >= 2000 && year <= 2100
        ? FinancialMonth._(year, int.parse(match[2]!))
        : null;
  }

  /// A reference with an explicit UTC offset for the intent service.
  static String zonedReference(DateTime value) {
    final local = value.toLocal();
    final minutes = local.timeZoneOffset.inMinutes;
    final absolute = minutes.abs();
    final sign = minutes < 0 ? '-' : '+';
    final hours = (absolute ~/ 60).toString().padLeft(2, '0');
    final remainder = (absolute % 60).toString().padLeft(2, '0');
    return '${local.toIso8601String()}$sign$hours:$remainder';
  }
}
