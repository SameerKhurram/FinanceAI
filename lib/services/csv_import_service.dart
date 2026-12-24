import 'dart:math';

import 'package:csv/csv.dart';

import '../models/expense_category.dart';
import '../models/finance_transaction.dart';
import '../utils/transaction_validator.dart';
import '../models/income_category.dart';
import 'categorization_service.dart';
import 'income_categorization_service.dart';

class CsvColumnMapping {
  const CsvColumnMapping({
    this.dateIndex,
    this.descriptionIndex,
    this.amountIndex,
    this.debitIndex,
    this.creditIndex,
    this.categoryIndex,
    this.typeIndex,
  });

  final int? dateIndex;
  final int? descriptionIndex;
  final int? amountIndex;
  final int? debitIndex;
  final int? creditIndex;
  final int? categoryIndex;
  final int? typeIndex;

  bool get hasAmountSource =>
      amountIndex != null || debitIndex != null || creditIndex != null;

  bool get usesDebitCreditColumns => debitIndex != null || creditIndex != null;

  bool get isComplete =>
      dateIndex != null && descriptionIndex != null && hasAmountSource;

  static const _unset = Object();

  CsvColumnMapping copyWith({
    Object? dateIndex = _unset,
    Object? descriptionIndex = _unset,
    Object? amountIndex = _unset,
    Object? debitIndex = _unset,
    Object? creditIndex = _unset,
    Object? categoryIndex = _unset,
    Object? typeIndex = _unset,
  }) {
    return CsvColumnMapping(
      dateIndex: identical(dateIndex, _unset)
          ? this.dateIndex
          : dateIndex as int?,
      descriptionIndex: identical(descriptionIndex, _unset)
          ? this.descriptionIndex
          : descriptionIndex as int?,
      amountIndex: identical(amountIndex, _unset)
          ? this.amountIndex
          : amountIndex as int?,
      debitIndex: identical(debitIndex, _unset)
          ? this.debitIndex
          : debitIndex as int?,
      creditIndex: identical(creditIndex, _unset)
          ? this.creditIndex
          : creditIndex as int?,
      categoryIndex: identical(categoryIndex, _unset)
          ? this.categoryIndex
          : categoryIndex as int?,
      typeIndex: identical(typeIndex, _unset)
          ? this.typeIndex
          : typeIndex as int?,
    );
  }
}

class CsvInvalidRow {
  const CsvInvalidRow({
    required this.rowNumber,
    required this.reason,
    required this.rawValues,
  });

  final int rowNumber;
  final String reason;
  final List<String> rawValues;
}

class CsvParsedRow {
  const CsvParsedRow({
    required this.rowNumber,
    required this.amount,
    required this.description,
    required this.date,
    required this.type,
    required this.category,
    required this.fingerprint,
    this.needsCategoryReview = false,
    this.categorySource,
    this.selected = true,
  });

  final int rowNumber;
  final double amount;
  final String description;
  final DateTime date;
  final String type;
  final String category;
  final String fingerprint;
  final bool needsCategoryReview;
  final String? categorySource;
  final bool selected;

  String get resolvedCategorySource =>
      categorySource ??
      (needsCategoryReview ? CategorySource.pending : CategorySource.user);

  CsvParsedRow copyWith({
    bool? selected,
    String? category,
    bool? needsCategoryReview,
    String? categorySource,
  }) {
    return CsvParsedRow(
      rowNumber: rowNumber,
      amount: amount,
      description: description,
      date: date,
      type: type,
      category: category ?? this.category,
      fingerprint: fingerprint,
      needsCategoryReview: needsCategoryReview ?? this.needsCategoryReview,
      categorySource: categorySource ?? this.categorySource,
      selected: selected ?? this.selected,
    );
  }

  FinanceTransaction toTransaction() {
    return FinanceTransaction(
      id: '',
      amount: amount,
      description: description,
      category: category,
      date: date,
      type: type,
      source: TransactionSource.csv,
      categorySource: resolvedCategorySource,
      importFingerprint: fingerprint,
      rawText: description,
    );
  }
}

class CsvParseResult {
  const CsvParseResult({
    required this.headers,
    required this.mapping,
    required this.validRows,
    required this.invalidRows,
  });

  final List<String> headers;
  final CsvColumnMapping mapping;
  final List<CsvParsedRow> validRows;
  final List<CsvInvalidRow> invalidRows;

  CsvParseResult copyWith({List<CsvParsedRow>? validRows}) => CsvParseResult(
    headers: headers,
    mapping: mapping,
    validRows: validRows ?? this.validRows,
    invalidRows: invalidRows,
  );
}

class CsvImportException implements Exception {
  const CsvImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _ExpenseCategorizationResult {
  const _ExpenseCategorizationResult({
    required this.category,
    required this.categorySource,
    required this.needsReview,
  });

  final String category;
  final String categorySource;
  final bool needsReview;
}

class CsvFileValidator {
  static const unsupportedWorkbookMessage =
      'Excel workbooks are not supported. Please export or save the statement as a CSV file.';

  static String? selectionError({String? fileName, required List<int> bytes}) {
    final lowerName = (fileName ?? '').toLowerCase().trim();
    if (lowerName.endsWith('.xlsx') ||
        lowerName.endsWith('.xls') ||
        lowerName.endsWith('.ods')) {
      return unsupportedWorkbookMessage;
    }

    if (looksLikeExcelWorkbook(bytes)) {
      return unsupportedWorkbookMessage;
    }

    return null;
  }

  static bool looksLikeExcelWorkbook(List<int> bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        bytes[2] == 0x03 &&
        bytes[3] == 0x04) {
      return true;
    }

    if (bytes.length >= 8 &&
        bytes[0] == 0xD0 &&
        bytes[1] == 0xCF &&
        bytes[2] == 0x11 &&
        bytes[3] == 0xE0 &&
        bytes[4] == 0xA1 &&
        bytes[5] == 0xB1 &&
        bytes[6] == 0x1A &&
        bytes[7] == 0xE1) {
      return true;
    }

    return false;
  }
}

class CsvImportService {
  CsvImportService({
    IncomeCategorizationService? incomeCategorizationService,
    CategorizationService? categorizationService,
  }) : _incomeCategorizer =
           incomeCategorizationService ?? IncomeCategorizationService(),
       _categorizationService =
           categorizationService ?? CategorizationService();

  final IncomeCategorizationService _incomeCategorizer;
  final CategorizationService _categorizationService;
  Map<String, Future<CategorySuggestion?>> _expenseSuggestionCache = {};
  Future<bool>? _backendAvailability;

  static const defaultCategorizationConcurrency = 3;

  void resetCategorizationSession() {
    _expenseSuggestionCache = {};
    _backendAvailability = null;
  }

  Future<CsvParseResult> categorizeExpenses(
    CsvParseResult result, {
    int maxConcurrent = defaultCategorizationConcurrency,
    bool Function()? shouldContinue,
  }) async {
    final eligibleRows = result.validRows
        .where(
          (row) =>
              row.type == TransactionType.expense && row.needsCategoryReview,
        )
        .toList(growable: false);
    if (eligibleRows.isEmpty || !(shouldContinue?.call() ?? true)) {
      return result;
    }

    var available = false;
    try {
      _backendAvailability ??= _categorizationService.isBackendAvailable();
      available = await _backendAvailability!;
    } on Object {
      _backendAvailability = Future<bool>.value(false);
    }

    if (!(shouldContinue?.call() ?? true)) return result;

    final categoriesByInput = <String, _ExpenseCategorizationResult>{};
    if (available) {
      final rowsByInput = <String, CsvParsedRow>{};
      for (final row in eligibleRows) {
        rowsByInput.putIfAbsent(_categorizationKey(row), () => row);
      }
      final inputs = rowsByInput.entries.toList(growable: false);
      var nextInput = 0;
      final workerCount = maxConcurrent.clamp(1, inputs.length).toInt();

      Future<void> worker() async {
        while (shouldContinue?.call() ?? true) {
          if (nextInput >= inputs.length) return;
          final entry = inputs[nextInput++];
          final row = entry.value;
          CategorySuggestion? suggestion;
          try {
            final pending = _expenseSuggestionCache.putIfAbsent(
              entry.key,
              () async {
                try {
                  return await _categorizationService.suggestCategory(
                    description: row.description,
                    amount: row.amount,
                  );
                } on Object {
                  return null;
                }
              },
            );
            suggestion = await pending;
          } on Object {
            suggestion = null;
          }
          final confident =
              suggestion != null &&
              suggestion.confidence != null &&
              suggestion.confidence! >= 0.40 &&
              ExpenseCategories.selectableNames.contains(suggestion.category);
          categoriesByInput[entry.key] = _ExpenseCategorizationResult(
            category: confident ? suggestion.category : 'Other',
            categorySource: confident
                ? CategorySource.ai
                : CategorySource.pending,
            needsReview: !confident,
          );
        }
      }

      await Future.wait(List.generate(workerCount, (_) => worker()));
    }

    if (!(shouldContinue?.call() ?? true)) return result;
    final resolvedRows = result.validRows
        .map((row) {
          if (row.type != TransactionType.expense || !row.needsCategoryReview) {
            return row;
          }
          final resolution = categoriesByInput[_categorizationKey(row)];
          return row.copyWith(
            category: resolution?.category ?? 'Other',
            categorySource:
                resolution?.categorySource ?? CategorySource.pending,
            needsCategoryReview: resolution?.needsReview ?? true,
          );
        })
        .toList(growable: false);
    return result.copyWith(validRows: resolvedRows);
  }

  String _categorizationKey(CsvParsedRow row) {
    final normalizedDescription = row.description
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();
    return '$normalizedDescription|${row.amount}';
  }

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

  static const _dateAliases = <_HeaderAlias>[
    _HeaderAlias('booking date', exactScore: 100),
    _HeaderAlias('transaction date', exactScore: 95),
    _HeaderAlias('txn date', exactScore: 95),
    _HeaderAlias('posting date', exactScore: 95),
    _HeaderAlias('trans date', exactScore: 95),
    _HeaderAlias('booked date', exactScore: 90),
    _HeaderAlias('date', exactScore: 90, tokenScore: 70),
    _HeaderAlias('value date', exactScore: 60),
  ];

  static const _descriptionAliases = <_HeaderAlias>[
    _HeaderAlias('description', exactScore: 100),
    _HeaderAlias('narration', exactScore: 95),
    _HeaderAlias('narrative', exactScore: 90),
    _HeaderAlias('particulars', exactScore: 90),
    _HeaderAlias('transaction details', exactScore: 85),
    _HeaderAlias('details', exactScore: 70),
    _HeaderAlias('merchant', exactScore: 70),
    _HeaderAlias('remarks', exactScore: 65),
  ];

  static const _amountAliases = <_HeaderAlias>[
    _HeaderAlias('transaction amount', exactScore: 100),
    _HeaderAlias('amount', exactScore: 95, tokenScore: 80),
    _HeaderAlias('amt', exactScore: 90, tokenScore: 80, wholeTokenOnly: true),
  ];

  static const _debitAliases = <_HeaderAlias>[
    _HeaderAlias('debit', exactScore: 100, tokenScore: 90),
    _HeaderAlias('withdrawal', exactScore: 90),
    _HeaderAlias('money out', exactScore: 85),
    _HeaderAlias('paid out', exactScore: 85),
    _HeaderAlias('dr', exactScore: 80, tokenScore: 80, wholeTokenOnly: true),
  ];

  static const _creditAliases = <_HeaderAlias>[
    _HeaderAlias('credit', exactScore: 100, tokenScore: 90),
    _HeaderAlias('money in', exactScore: 85),
    _HeaderAlias('paid in', exactScore: 85),
    _HeaderAlias('deposit', exactScore: 75, wholeTokenOnly: true),
    _HeaderAlias('cr', exactScore: 80, tokenScore: 80, wholeTokenOnly: true),
  ];

  static const _categoryAliases = <_HeaderAlias>[
    _HeaderAlias('expense category', exactScore: 100),
    _HeaderAlias('category', exactScore: 95),
  ];

  static const _typeAliases = <_HeaderAlias>[
    _HeaderAlias('transaction type', exactScore: 100),
    _HeaderAlias('type', exactScore: 95),
  ];

  CsvParseResult parse({required String content, CsvColumnMapping? mapping}) {
    var trimmed = _stripBom(content).trim();
    if (trimmed.isEmpty) {
      throw const CsvImportException('The selected CSV file is empty.');
    }

    final delimiter = _detectDelimiter(trimmed);
    List<List<dynamic>> rows;
    try {
      rows = CsvToListConverter(
        fieldDelimiter: delimiter,
        shouldParseNumbers: false,
        eol: '\n',
      ).convert(_normalizeNewlines(trimmed));
    } on Object {
      throw const CsvImportException(
        'This file could not be read as a CSV. Please check the format and try again.',
      );
    }

    rows = rows
        .where((row) => row.any((cell) => cell.toString().trim().isNotEmpty))
        .toList();

    if (rows.isEmpty) {
      throw const CsvImportException(
        'The selected CSV file has no usable rows.',
      );
    }

    final headerIndex = _findHeaderRowIndex(rows);
    final hasHeader = headerIndex != null;
    final headerRow = hasHeader
        ? rows[headerIndex]
              .map((cell) => _stripBom(cell.toString()).trim())
              .toList()
        : List<String>.generate(
            rows.first.length,
            (index) => 'Column ${index + 1}',
          );
    final dataRows = hasHeader ? rows.skip(headerIndex + 1) : rows;
    final resolvedMapping = mapping ?? suggestMapping(headerRow);

    final validRows = <CsvParsedRow>[];
    final invalidRows = <CsvInvalidRow>[];
    var rowNumber = hasHeader ? headerIndex + 2 : 1;

    for (final row in dataRows) {
      final values = row.map((cell) => cell.toString().trim()).toList();
      final parsed = _parseRow(
        rowNumber: rowNumber,
        values: values,
        mapping: resolvedMapping,
      );
      if (parsed != null) {
        validRows.add(parsed);
      } else {
        invalidRows.add(
          CsvInvalidRow(
            rowNumber: rowNumber,
            reason: _rowError(values, resolvedMapping),
            rawValues: values,
          ),
        );
      }
      rowNumber += 1;
    }

    return CsvParseResult(
      headers: headerRow,
      mapping: resolvedMapping,
      validRows: validRows,
      invalidRows: invalidRows,
    );
  }

  CsvColumnMapping suggestMapping(List<String> headers) {
    final used = <int>{};

    int? pick(
      List<_HeaderAlias> aliases, {
      bool Function(String normalized)? reject,
    }) {
      var bestIndex = -1;
      var bestScore = 0;
      for (var i = 0; i < headers.length; i++) {
        if (used.contains(i)) {
          continue;
        }
        final normalized = _normalizeHeader(headers[i]);
        if (reject != null && reject(normalized)) {
          continue;
        }
        final score = _scoreHeader(normalized, aliases);
        if (score > bestScore) {
          bestScore = score;
          bestIndex = i;
        }
      }
      if (bestScore <= 0) {
        return null;
      }
      used.add(bestIndex);
      return bestIndex;
    }

    final debitIndex = pick(_debitAliases);
    final creditIndex = pick(_creditAliases);
    final amountIndex = pick(
      _amountAliases,
      reject: (normalized) {
        return normalized.contains('balance') ||
            normalized.contains('date') ||
            normalized.contains('debit') ||
            normalized.contains('credit');
      },
    );
    final dateIndex = pick(_dateAliases);
    final descriptionIndex = pick(_descriptionAliases);
    final categoryIndex = pick(_categoryAliases);
    final typeIndex = pick(_typeAliases);

    return CsvColumnMapping(
      dateIndex: dateIndex,
      descriptionIndex: descriptionIndex,
      amountIndex: amountIndex,
      debitIndex: debitIndex,
      creditIndex: creditIndex,
      categoryIndex: categoryIndex,
      typeIndex: typeIndex,
    );
  }

  String _stripBom(String value) {
    if (value.startsWith('\uFEFF')) {
      return value.substring(1);
    }
    return value;
  }

  String _normalizeNewlines(String content) {
    return content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }

  String _detectDelimiter(String content) {
    final lines = _normalizeNewlines(content).split('\n');
    var comma = 0;
    var semicolon = 0;
    var tab = 0;
    for (final line in lines.take(40)) {
      comma = max(comma, ','.allMatches(line).length);
      semicolon = max(semicolon, ';'.allMatches(line).length);
      tab = max(tab, '\t'.allMatches(line).length);
    }
    if (semicolon > comma && semicolon >= tab) {
      return ';';
    }
    if (tab > comma && tab >= semicolon) {
      return '\t';
    }
    return ',';
  }

  int? _findHeaderRowIndex(List<List<dynamic>> rows) {
    var bestIndex = -1;
    var bestScore = 0;
    final scanLimit = min(rows.length, 40);
    for (var i = 0; i < scanLimit; i++) {
      final cells = rows[i]
          .map((cell) => _stripBom(cell.toString()).trim())
          .toList();
      final score = _headerRowScore(cells);
      if (score > bestScore) {
        bestScore = score;
        bestIndex = i;
      }
    }
    if (bestScore >= 2) {
      return bestIndex;
    }
    return null;
  }

  int _headerRowScore(List<String> cells) {
    var roles = 0;
    if (_bestScoreInRow(cells, _dateAliases) > 0) {
      roles += 1;
    }
    if (_bestScoreInRow(cells, _descriptionAliases) > 0) {
      roles += 1;
    }
    if (_bestScoreInRow(
          cells,
          _amountAliases,
          reject: (normalized) =>
              normalized.contains('balance') || normalized.contains('date'),
        ) >
        0) {
      roles += 1;
    }
    if (_bestScoreInRow(cells, _debitAliases) > 0) {
      roles += 1;
    }
    if (_bestScoreInRow(cells, _creditAliases) > 0) {
      roles += 1;
    }
    if (_bestScoreInRow(cells, _categoryAliases) > 0) {
      roles += 1;
    }
    return roles;
  }

  int _bestScoreInRow(
    List<String> cells,
    List<_HeaderAlias> aliases, {
    bool Function(String normalized)? reject,
  }) {
    var best = 0;
    for (final cell in cells) {
      final normalized = _normalizeHeader(cell);
      if (reject != null && reject(normalized)) {
        continue;
      }
      best = max(best, _scoreHeader(normalized, aliases));
    }
    return best;
  }

  String _normalizeHeader(String raw) {
    return _stripBom(
      raw,
    ).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  int _scoreHeader(String normalized, List<_HeaderAlias> aliases) {
    if (normalized.isEmpty) {
      return 0;
    }

    final tokens = normalized.split(RegExp(r'\s+'));
    var best = 0;
    for (final alias in aliases) {
      if (normalized == alias.phrase) {
        best = max(best, alias.exactScore);
        continue;
      }
      if (alias.wholeTokenOnly) {
        if (tokens.contains(alias.phrase)) {
          best = max(best, alias.tokenScore);
        }
        continue;
      }
      final aliasTokens = alias.phrase.split(' ');
      if (_containsConsecutiveTokens(tokens, aliasTokens)) {
        best = max(best, alias.tokenScore);
      }
    }
    return best;
  }

  bool _containsConsecutiveTokens(
    List<String> tokens,
    List<String> aliasTokens,
  ) {
    if (aliasTokens.isEmpty || aliasTokens.length > tokens.length) {
      return false;
    }
    for (var i = 0; i <= tokens.length - aliasTokens.length; i++) {
      var matched = true;
      for (var j = 0; j < aliasTokens.length; j++) {
        if (tokens[i + j] != aliasTokens[j]) {
          matched = false;
          break;
        }
      }
      if (matched) {
        return true;
      }
    }
    return false;
  }

  CsvParsedRow? _parseRow({
    required int rowNumber,
    required List<String> values,
    required CsvColumnMapping mapping,
  }) {
    if (!mapping.isComplete) {
      return null;
    }

    final dateText = _cell(values, mapping.dateIndex);
    final description = _cell(values, mapping.descriptionIndex);
    final categoryText = _cell(values, mapping.categoryIndex);
    final parsedDate = parseFlexibleDate(dateText);
    final amountInfo = _extractAmount(values, mapping);

    if (parsedDate == null ||
        amountInfo == null ||
        amountInfo.isSkipped ||
        description.isEmpty) {
      return null;
    }

    final typeResolution = _resolveType(values, mapping, amountInfo);
    if (typeResolution.error != null) return null;
    final type = typeResolution.type!;
    final normalizedCategory = ExpenseCategories.normalize(categoryText);
    final validExpenseCategory = ExpenseCategories.selectableNames.contains(
      normalizedCategory,
    );
    final explicitIncomeCategory = IncomeCategories.selectableNames.firstWhere(
      (candidate) =>
          candidate.toLowerCase() == categoryText.trim().toLowerCase(),
      orElse: () => '',
    );
    final incomeCategoryIsExplicit =
        type == TransactionType.income && explicitIncomeCategory.isNotEmpty;
    final category = type == TransactionType.income
        ? incomeCategoryIsExplicit
              ? explicitIncomeCategory
              : _incomeCategorizer.categorize(description)
        : validExpenseCategory
        ? normalizedCategory
        : 'Other';

    return CsvParsedRow(
      rowNumber: rowNumber,
      amount: amountInfo.amount!,
      description: description,
      date: parsedDate,
      type: type,
      category: category,
      needsCategoryReview: type == TransactionType.income
          ? !incomeCategoryIsExplicit
          : !validExpenseCategory,
      fingerprint:
          '${TransactionValidator.fingerprint(date: parsedDate, amount: amountInfo.amount!, description: description, source: TransactionSource.csv)}|$type',
    );
  }

  String _rowError(List<String> values, CsvColumnMapping mapping) {
    if (!mapping.isComplete) {
      return 'CSV columns are not mapped yet.';
    }
    if (_cell(values, mapping.descriptionIndex).isEmpty) {
      return 'Missing description.';
    }
    if (parseFlexibleDate(_cell(values, mapping.dateIndex)) == null) {
      return 'Invalid or missing date.';
    }
    final amountInfo = _extractAmount(values, mapping);
    if (amountInfo?.skipReason != null) {
      return amountInfo!.skipReason!;
    }
    if (amountInfo == null) {
      return 'Invalid or missing amount.';
    }
    final typeResolution = _resolveType(values, mapping, amountInfo);
    if (typeResolution.error != null) return typeResolution.error!;
    return 'This row could not be imported.';
  }

  _TypeResolution _resolveType(
    List<String> values,
    CsvColumnMapping mapping,
    _AmountInfo amountInfo,
  ) {
    final rawType = _cell(values, mapping.typeIndex);
    if (rawType.isEmpty) {
      return _TypeResolution(type: amountInfo.type ?? TransactionType.expense);
    }

    final explicitType = switch (rawType.toLowerCase()) {
      'income' => TransactionType.income,
      'expense' => TransactionType.expense,
      _ => null,
    };
    if (explicitType == null) {
      return const _TypeResolution(
        error: 'Invalid transaction Type. Use Income or Expense.',
      );
    }

    if (mapping.usesDebitCreditColumns) {
      if (amountInfo.type != explicitType) {
        return const _TypeResolution(
          error: 'Type conflicts with the Debit/Credit direction.',
        );
      }
      return _TypeResolution(type: explicitType);
    }

    final amount = TransactionValidator.parseAmount(
      _cell(values, mapping.amountIndex),
    );
    if (amount != null &&
        amount < 0 &&
        explicitType == TransactionType.income) {
      return const _TypeResolution(
        error: 'Income Type conflicts with a negative Amount.',
      );
    }
    return _TypeResolution(type: explicitType);
  }

  String _cell(List<String> values, int? index) {
    if (index == null || index < 0 || index >= values.length) {
      return '';
    }
    return values[index].trim();
  }

  _AmountInfo? _extractAmount(List<String> values, CsvColumnMapping mapping) {
    if (mapping.usesDebitCreditColumns) {
      final debitText = _cell(values, mapping.debitIndex);
      final creditText = _cell(values, mapping.creditIndex);
      final debit = TransactionValidator.parseAmount(debitText);
      final credit = TransactionValidator.parseAmount(creditText);
      if ((debitText.isNotEmpty &&
              (debit == null || !debit.isFinite || debit < 0)) ||
          (creditText.isNotEmpty &&
              (credit == null || !credit.isFinite || credit < 0))) {
        return const _AmountInfo(skipReason: 'Invalid Debit or Credit amount.');
      }
      if (debit != null && debit > 0 && credit != null && credit > 0) {
        return const _AmountInfo(
          skipReason: 'Both Debit and Credit have amounts. Review this row.',
        );
      }
      if (debit != null && debit > 0) {
        return _AmountInfo(amount: debit, type: TransactionType.expense);
      }
      if (credit != null && credit > 0) {
        return _AmountInfo(amount: credit, type: TransactionType.income);
      }
      return const _AmountInfo(skipReason: 'No Debit or Credit amount.');
    }

    final amount = TransactionValidator.parseAmount(
      _cell(values, mapping.amountIndex),
    );
    if (amount == null || amount == 0) {
      return null;
    }
    if (amount < 0) {
      return _AmountInfo(amount: amount.abs(), type: TransactionType.expense);
    }
    return _AmountInfo(amount: amount, type: TransactionType.expense);
  }

  DateTime? parseFlexibleDate(String raw) {
    final value = raw.trim();
    if (value.isEmpty) {
      return null;
    }

    final iso = DateTime.tryParse(value);
    if (iso != null) {
      return iso;
    }

    final namedMonth = _parseNamedMonthDate(value);
    if (namedMonth != null) {
      return namedMonth;
    }

    final cleaned = value
        .replaceAll('T', ' ')
        .split(' ')
        .first
        .replaceAll('.', '/');
    final parts = cleaned.split(RegExp(r'[-/]'));
    if (parts.length != 3) {
      return null;
    }

    final first = int.tryParse(parts[0]);
    final second = int.tryParse(parts[1]);
    final third = int.tryParse(parts[2]);
    if (first == null || second == null || third == null) {
      return null;
    }

    if (parts[0].length == 4) {
      return DateTime(first, second, third);
    }
    if (parts[2].length == 4) {
      if (first > 12) {
        return DateTime(third, second, first);
      }
      if (second > 12) {
        return DateTime(third, first, second);
      }
      return DateTime(third, second, first);
    }
    return null;
  }

  DateTime? _parseNamedMonthDate(String value) {
    final match = RegExp(
      r'^(\d{1,2})[ \-]([A-Za-z]{3,9})[ \-](\d{2,4})$',
    ).firstMatch(value.trim());
    if (match == null) {
      return null;
    }

    final day = int.parse(match.group(1)!);
    final month = _monthNames[match.group(2)!.toLowerCase()];
    var year = int.parse(match.group(3)!);
    if (month == null || day < 1 || day > 31) {
      return null;
    }
    if (year < 100) {
      year += 2000;
    }
    return DateTime(year, month, day);
  }
}

class _HeaderAlias {
  const _HeaderAlias(
    this.phrase, {
    required this.exactScore,
    this.tokenScore = 0,
    this.wholeTokenOnly = false,
  });

  final String phrase;
  final int exactScore;
  final int tokenScore;
  final bool wholeTokenOnly;
}

class _AmountInfo {
  const _AmountInfo({this.amount, this.type, this.skipReason});

  final double? amount;
  final String? type;
  final String? skipReason;

  bool get isSkipped => skipReason != null;
}

class _TypeResolution {
  const _TypeResolution({this.type, this.error});

  final String? type;
  final String? error;
}
