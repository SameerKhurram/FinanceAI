import '../../models/finance_transaction.dart';
import '../../utils/transaction_validator.dart';
import 'sms_transaction_parser.dart';

class GenericFinancialSmsParser implements SmsTransactionParser {
  static const financialKeywords = [
    'debited',
    'credited',
    'debit',
    'credit',
    'spent',
    'purchase',
    'purchased',
    'txn',
    'transaction',
    'withdraw',
    'withdrawal',
    'deposit',
    'transferred',
    'transfer',
    'sent to',
    'received from',
    'paid to',
    'payment',
    'account',
    'a/c',
    'pk r',
    'pkr',
    'rs.',
    'rs ',
    'inr',
    'balance',
  ];

  /// Comma-grouped amounts require at least one thousands separator so that
  /// `PKR 3000` is not captured as `300` by `[0-9]{1,3}`.
  static final _amountToken =
      r'([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?)';

  static final _amountPatterns = [
    RegExp(
      '(?:pkr|rs\\.?|inr|usd|\\\$)\\s*$_amountToken',
      caseSensitive: false,
    ),
    RegExp('$_amountToken\\s*(?:pkr|rs\\.?|inr)', caseSensitive: false),
    RegExp('(?:amount|amt)[:\\s]+$_amountToken', caseSensitive: false),
  ];

  static const _monthNames = <String, int>{
    'jan': 1,
    'january': 1,
    'feb': 2,
    'february': 2,
    'mar': 3,
    'march': 3,
    'apr': 4,
    'april': 4,
    'may': 5,
    'jun': 6,
    'june': 6,
    'jul': 7,
    'july': 7,
    'aug': 8,
    'august': 8,
    'sep': 9,
    'sept': 9,
    'september': 9,
    'oct': 10,
    'october': 10,
    'nov': 11,
    'november': 11,
    'dec': 12,
    'december': 12,
  };

  static final _namedMonthDate = RegExp(
    r'\b(\d{1,2})[ \-/]([A-Za-z]{3,9})[ \-/](\d{2,4})\b',
  );

  static final _merchantPatterns = [
    RegExp(
      r'(?:purchase(?:d)?(?:\s+at)?|paid to|sent to|received from)\s+([A-Za-z][A-Za-z0-9&.\s-]{1,40}?)(?=\s+on\b|\s+at\b|\s+tid\b|\s+ref\b|,|\.|$)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bas\s+([A-Za-z][A-Za-z\s]{1,30}?)(?=\s+on\b|,|\.|$)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bat\s+([A-Za-z][A-Za-z][A-Za-z0-9&.\s-]{0,38}?)(?=\s+on\b|\s+at\b|\s+tid\b|\s+ref\b|,|\.|$)',
      caseSensitive: false,
    ),
  ];

  static final _incoming = RegExp(
    r'\b(?:credited|received|deposited|refunded\s+to\s+(?:your\s+)?(?:account|a/c)|refund\s+received)\b',
    caseSensitive: false,
  );
  static final _outgoing = RegExp(
    r'\b(?:debited|spent|sent\s+to|transferred\s+to|paid\s+to|payment\s+made\s+to|withdrawn|withdrawal|withdraw|purchased|purchase)\b',
    caseSensitive: false,
  );

  @override
  ParsedSmsTransaction parse(DeviceSmsMessage message) {
    final body = message.body.trim();
    if (body.isEmpty) {
      return ParsedSmsTransaction(
        rawMessage: message,
        isFinancial: false,
        validationError: 'Empty message.',
      );
    }

    if (!_looksFinancial(body)) {
      return ParsedSmsTransaction(
        rawMessage: message,
        isFinancial: false,
        validationError: 'Not a financial transaction message.',
      );
    }

    final amount = _extractAmount(body);
    final date = _extractDate(body) ?? message.receivedAt;
    final description = _extractDescription(body, message.address);
    final type = _extractType(body);

    String? validationError;
    if (type == null) {
      validationError =
          'Could not determine whether this is income or expense.';
    } else if (amount == null || amount <= 0) {
      validationError = 'Could not extract a valid amount.';
    } else if (description.trim().isEmpty) {
      validationError = 'Could not extract a description.';
    } else if (date == null) {
      validationError = 'Could not determine the transaction date.';
    }

    return ParsedSmsTransaction(
      rawMessage: message,
      isFinancial: true,
      amount: amount,
      date: date,
      description: description,
      type: type,
      validationError: validationError,
    );
  }

  bool _looksFinancial(String body) {
    final lower = body.toLowerCase();
    return financialKeywords.any(lower.contains);
  }

  double? _extractAmount(String body) {
    for (final pattern in _amountPatterns) {
      final match = pattern.firstMatch(body);
      if (match == null) {
        continue;
      }
      final amount = TransactionValidator.parseAmount(match.group(1) ?? '');
      if (amount != null &&
          amount > 0 &&
          !_looksLikeIdOrPhone(match.group(1)!)) {
        return amount;
      }
    }
    return null;
  }

  bool _looksLikeIdOrPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 10) {
      return true;
    }
    if (digits.startsWith('0') && digits.length >= 8) {
      return true;
    }
    return false;
  }

  DateTime? _extractDate(String body) {
    DateTime? parsed;

    final named = _namedMonthDate.firstMatch(body);
    if (named != null) {
      parsed = _dateFromNamedMonth(
        named.group(1)!,
        named.group(2)!,
        named.group(3)!,
      );
    }

    if (parsed == null) {
      final iso = RegExp(r'\b(\d{4}-\d{2}-\d{2})\b').firstMatch(body);
      if (iso != null) {
        parsed = DateTime.tryParse(iso.group(1)!);
      }
    }

    if (parsed == null) {
      final slash = RegExp(
        r'\b(\d{1,2})[/-](\d{1,2})[/-](\d{2,4})\b',
      ).firstMatch(body);
      if (slash != null) {
        final first = int.parse(slash.group(1)!);
        final second = int.parse(slash.group(2)!);
        var year = int.parse(slash.group(3)!);
        if (year < 100) {
          year += 2000;
        }
        parsed = DateTime(year, second, first);
      }
    }

    if (parsed == null) {
      return null;
    }

    final time = RegExp(r'\b(\d{1,2}):(\d{2})\b').firstMatch(body);
    if (time != null) {
      final hour = int.parse(time.group(1)!);
      final minute = int.parse(time.group(2)!);
      if (hour <= 23 && minute <= 59) {
        return DateTime(parsed.year, parsed.month, parsed.day, hour, minute);
      }
    }

    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  DateTime? _dateFromNamedMonth(
    String dayText,
    String monthText,
    String yearText,
  ) {
    final day = int.tryParse(dayText);
    final month = _monthNames[monthText.toLowerCase()];
    var year = int.tryParse(yearText);
    if (day == null || month == null || year == null || day < 1 || day > 31) {
      return null;
    }
    if (year < 100) {
      year += 2000;
    }
    return DateTime(year, month, day);
  }

  String _extractDescription(String body, String? address) {
    final actionPatterns = <(RegExp, String)>[
      (
        RegExp(
          r'refund(?:\s+of\s+(?:(?:pkr|rs\.?|inr|usd|\$)\s*)?[0-9][0-9,]*(?:\.[0-9]+)?)?\s+received\s+from\s+([^,\.]+)',
          caseSensitive: false,
        ),
        'Refund received from',
      ),
      (
        RegExp(
          r'refund(?:\s+of\s+(?:(?:pkr|rs\.?|inr|usd|\$)\s*)?[0-9][0-9,]*(?:\.[0-9]+)?)?\s+received(?:\s+(?:in|to)\s+(?:your\s+)?(?:account|a/c))?(?:\s+from\s+([^,\.]+))?',
          caseSensitive: false,
        ),
        'Refund received',
      ),
      (
        RegExp(r'payment\s+received\s+from\s+([^,\.]+)', caseSensitive: false),
        'Payment received from',
      ),
      (
        RegExp(r'received\s+from\s+([^,\.]+)', caseSensitive: false),
        'Received from',
      ),
      (RegExp(r'sent\s+to\s+([^,\.]+)', caseSensitive: false), 'Sent to'),
      (RegExp(r'paid\s+to\s+([^,\.]+)', caseSensitive: false), 'Paid to'),
      (
        RegExp(r'payment\s+made\s+to\s+([^,\.]+)', caseSensitive: false),
        'Payment made to',
      ),
      (
        RegExp(r'card\s+purchase\s+at\s+([^,\.]+)', caseSensitive: false),
        'Purchase at',
      ),
      (RegExp(r'spent\s+at\s+([^,\.]+)', caseSensitive: false), 'Spent at'),
      (
        RegExp(r'withdrawn\s+from\s+([^,\.]+)', caseSensitive: false),
        'Withdrawn from',
      ),
    ];
    for (final (pattern, prefix) in actionPatterns) {
      final match = pattern.firstMatch(body);
      if (match == null) continue;
      final detail = _cleanDescription(match.group(1) ?? '');
      if (detail.isEmpty || _isJunkDescription(detail)) return prefix;
      final cleanedDetail = _trimDescriptionNoise(detail);
      return cleanedDetail.isEmpty ? prefix : '$prefix $cleanedDetail';
    }

    for (final pattern in _merchantPatterns) {
      for (final match in pattern.allMatches(body)) {
        final candidate = _cleanDescription(match.group(1) ?? '');
        if (!_isJunkDescription(candidate)) {
          return candidate;
        }
      }
    }

    final debitedPurpose = _extractDebitedForPurpose(body);
    if (debitedPurpose != null) return debitedPurpose;

    final sender = address?.trim() ?? '';
    if (sender.isNotEmpty && !_isJunkDescription(sender)) {
      return 'SMS from $sender';
    }

    return _extractType(body) == TransactionType.income
        ? 'Credit transaction'
        : 'Debit transaction';
  }

  String? _extractDebitedForPurpose(String body) {
    final match = RegExp(
      r'\bdebited\s+for\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(body);
    if (match == null) return null;

    var purpose = _cleanDescription(match.group(1) ?? '');
    purpose = _trimDescriptionNoise(purpose)
        .replaceFirst(
          RegExp(
            r'\s+(?:if\s+you\s+have\s+not|please\s+(?:inform|contact|call)|for\s+assistance|thank\s+you\b).*$',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(
          RegExp(
            r'\s+(?:reference(?:\s+id)?|ref(?:erence)?|tid|txn|transaction\s+id)[:\s#].*$',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(RegExp(r'[,;:.]+$'), '')
        .trim();

    final normalized = purpose
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    const genericPurposes = {
      'account',
      'bank transaction',
      'debit',
      'debit transaction',
      'debited',
      'payment',
      'purchase',
      'transaction',
      'your account',
    };
    if (_isJunkDescription(purpose) ||
        genericPurposes.contains(normalized) ||
        RegExp(r'^(?:(?:pkr|rs|inr|usd)\s*)?[\d,.]+$').hasMatch(normalized)) {
      return null;
    }
    return purpose;
  }

  String _trimDescriptionNoise(String value) {
    return value
        .replaceFirst(
          RegExp(r'\s+(?:on|at)\s+\d{1,2}[:/-].*$', caseSensitive: false),
          '',
        )
        .replaceFirst(
          RegExp(
            r'\s+(?:tid|ref|txn|transaction id)[:\s#].*$',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(
          RegExp(r'\s+(?:available )?balance\b.*$', caseSensitive: false),
          '',
        )
        .trim();
  }

  String _cleanDescription(String raw) {
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  bool _isJunkDescription(String value) {
    final compact = value.trim();
    if (compact.isEmpty || compact.length < 2) {
      return true;
    }

    final lower = compact.toLowerCase();
    const stopWords = {
      'your account',
      'account',
      'the transaction',
      'this transaction',
      'us',
    };
    if (stopWords.contains(lower)) {
      return true;
    }

    final digitsOnly = compact.replaceAll(RegExp(r'[\s\-()+.]'), '');
    if (RegExp(r'^\d+$').hasMatch(digitsOnly)) {
      return true;
    }
    if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(compact)) {
      return true;
    }
    if (RegExp(
      r'^(tid|ref|id|txn)[:\s#]*\d+',
      caseSensitive: false,
    ).hasMatch(compact)) {
      return true;
    }
    if (_namedMonthDate.hasMatch(compact) && compact.length <= 20) {
      return true;
    }
    return false;
  }

  String? _extractType(String body) {
    final incoming = _incoming.hasMatch(body);
    final outgoing = _outgoing.hasMatch(body);
    if (incoming == outgoing) return null;
    return incoming ? TransactionType.income : TransactionType.expense;
  }
}

class SmsParserRegistry {
  SmsParserRegistry({List<SmsTransactionParser>? parsers})
    : _parsers = parsers ?? [GenericFinancialSmsParser()];

  final List<SmsTransactionParser> _parsers;

  ParsedSmsTransaction parse(DeviceSmsMessage message) {
    ParsedSmsTransaction? best;
    for (final parser in _parsers) {
      final parsed = parser.parse(message);
      if (parsed.isValid) {
        return parsed;
      }
      best ??= parsed;
      if (parsed.isFinancial &&
          best.validationError != null &&
          parsed.isFinancial) {
        best = parsed;
      }
    }
    return best ??
        ParsedSmsTransaction(
          rawMessage: message,
          isFinancial: false,
          validationError: 'No parser could read this message.',
        );
  }
}
