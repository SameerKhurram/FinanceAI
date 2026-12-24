import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/services/csv_import_service.dart';
import 'package:ai_finance_app/services/income_categorization_service.dart';
import 'package:ai_finance_app/services/categorization_service.dart';

class _FakeCategorization extends CategorizationService {
  bool available = true;
  int healthChecks = 0;
  int requests = 0;
  int activeRequests = 0;
  int maxActiveRequests = 0;
  double? confidence = 0.9;
  String predictedCategory = 'Travel';
  Completer<CategorySuggestion?>? responseGate;
  final requestedInputs = <(String, double?)>[];

  @override
  Future<bool> isBackendAvailable() async {
    healthChecks++;
    return available;
  }

  @override
  Future<CategorySuggestion?> suggestCategory({
    required String description,
    double? amount,
  }) async {
    requests++;
    activeRequests++;
    if (activeRequests > maxActiveRequests) {
      maxActiveRequests = activeRequests;
    }
    requestedInputs.add((description, amount));
    try {
      final gate = responseGate;
      if (gate != null) return await gate.future;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      return CategorySuggestion(
        category: predictedCategory,
        confidence: confidence,
      );
    } finally {
      activeRequests--;
    }
  }
}

void main() {
  final service = CsvImportService();
  CsvParsedRow incomeRow(String description, String category) => service
      .parse(
        content:
            'Date,Description,Debit,Credit,Category\n2026-10-10,$description,,500,$category\n',
      )
      .validRows
      .single;

  group('optional CSV transaction Type column', () {
    test(
      'auto-detects Type and whitespace/case-insensitive Transaction Type',
      () {
        for (final header in ['Type', 'Transaction   Type']) {
          final parsed = service.parse(
            content:
                'Date,Description,Amount,$header,Category\n2026-11-15,Monthly salary credited,50000, income ,\n',
          );
          expect(parsed.mapping.typeIndex, 3);
          expect(parsed.validRows.single.type, TransactionType.income);
          expect(parsed.validRows.single.category, 'Salary');
          expect(
            parsed.validRows.single.toTransaction().categorySource,
            CategorySource.pending,
          );
        }
      },
    );

    test('Type mapping can be assigned and cleared with copyWith', () {
      const initial = CsvColumnMapping(
        dateIndex: 0,
        descriptionIndex: 1,
        amountIndex: 2,
      );
      final mapped = initial.copyWith(typeIndex: 3);
      expect(mapped.typeIndex, 3);
      expect(mapped.copyWith(typeIndex: null).typeIndex, isNull);

      final parsed = service.parse(
        content:
            'Date,Description,Amount,Transaction Type\n2026-11-15,Monthly salary credited,50000,Income\n',
        mapping: mapped,
      );
      expect(parsed.validRows.single.type, TransactionType.income);
    });

    test(
      'Amount-only type values resolve mixed rows and route categorization',
      () async {
        final ml = _FakeCategorization();
        final csv = CsvImportService(categorizationService: ml);
        final parsed = csv.parse(
          content: '''
Date,Description,Amount,Type,Category
2026-11-15,Monthly salary credited,50000,Income,
2026-11-15,Groceries,2500,Expense,
2026-11-15,Explicit income,1000,Income,Business
2026-11-15,Explicit expense,300,Expense,Food
''',
        );
        final resolved = await csv.categorizeExpenses(parsed);

        expect(resolved.validRows.map((row) => row.type), [
          TransactionType.income,
          TransactionType.expense,
          TransactionType.income,
          TransactionType.expense,
        ]);
        expect(resolved.validRows.map((row) => row.category), [
          'Salary',
          'Travel',
          'Business',
          'Food',
        ]);
        expect(ml.healthChecks, 1);
        expect(ml.requests, 1);
        expect(resolved.validRows.map((row) => row.resolvedCategorySource), [
          CategorySource.pending,
          CategorySource.ai,
          CategorySource.user,
          CategorySource.user,
        ]);
        for (final row in resolved.validRows) {
          final transaction = row.toTransaction();
          expect(transaction.type, row.type);
          expect(transaction.category, row.category);
          expect(transaction.categorySource, row.resolvedCategorySource);
        }
      },
    );

    test(
      'blank Type preserves existing amount fallback and no-Type behavior',
      () {
        final parsed = service.parse(
          content: '''
Date,Description,Amount,Type
2026-11-15,Positive amount,500,
2026-11-15,Negative amount,-250,
''',
        );
        expect(parsed.validRows.map((row) => row.type), [
          TransactionType.expense,
          TransactionType.expense,
        ]);
        expect(parsed.validRows.map((row) => row.amount), [500.0, 250.0]);
        expect(
          service
              .parse(
                content: 'Date,Description,Amount\n2026-11-15,Purchase,500\n',
              )
              .validRows
              .single
              .type,
          TransactionType.expense,
        );
      },
    );

    test('nonblank invalid Type is rejected with a clear reason', () {
      final parsed = service.parse(
        content:
            'Date,Description,Amount,Type\n2026-11-15,Purchase,500,Transfer\n',
      );
      expect(parsed.validRows, isEmpty);
      expect(
        parsed.invalidRows.single.reason,
        contains('Invalid transaction Type'),
      );
    });

    test(
      'Debit and Credit direction is preserved and Type conflicts are rejected',
      () {
        final parsed = service.parse(
          content: '''
Date,Description,Debit,Credit,Type
2026-11-15,Debit agrees,500,, Expense
2026-11-15,Credit agrees,,600,Income
2026-11-15,Debit conflict,100,,Income
2026-11-15,Credit conflict,,200,Expense
2026-11-15,Blank type debit,50,,
2026-11-15,Blank type credit,,70,
''',
        );
        expect(parsed.validRows.map((row) => row.type), [
          TransactionType.expense,
          TransactionType.income,
          TransactionType.expense,
          TransactionType.income,
        ]);
        expect(parsed.invalidRows, hasLength(2));
        expect(
          parsed.invalidRows[0].reason,
          contains('conflicts with the Debit/Credit'),
        );
        expect(
          parsed.invalidRows[1].reason,
          contains('conflicts with the Debit/Credit'),
        );
      },
    );

    test(
      'negative Expense is accepted, negative Income conflicts, zero is invalid',
      () {
        final parsed = service.parse(
          content: '''
Date,Description,Amount,Type
2026-11-15,Negative expense,-500,Expense
2026-11-15,Negative income,-600,Income
2026-11-15,Zero amount,0,Income
''',
        );
        expect(parsed.validRows, hasLength(1));
        expect(parsed.validRows.single.type, TransactionType.expense);
        expect(parsed.validRows.single.amount, 500.0);
        expect(parsed.invalidRows, hasLength(2));
        expect(parsed.invalidRows.first.reason, contains('negative Amount'));
        expect(parsed.invalidRows.last.reason, contains('amount'));
      },
    );

    test('typed Income uses rules and never requests Expense ML', () async {
      final ml = _FakeCategorization();
      final csv = CsvImportService(categorizationService: ml);
      final parsed = csv.parse(
        content:
            'Date,Description,Amount,Type,Category\n2026-11-15,Monthly salary credited,50000,Income,\n',
      );
      final resolved = await csv.categorizeExpenses(parsed);
      final row = resolved.validRows.single;
      expect(row.type, TransactionType.income);
      expect(row.category, 'Salary');
      expect(row.toTransaction().categorySource, CategorySource.pending);
      expect(ml.healthChecks, 0);
      expect(ml.requests, 0);
    });

    test('categorization preserves the type-suffixed fingerprint', () async {
      final ml = _FakeCategorization();
      final csv = CsvImportService(categorizationService: ml);
      final parsed = csv.parse(
        content:
            'Date,Description,Amount,Type\n2026-11-15,Purchase,500,Expense\n',
      );
      final original = parsed.validRows.single.fingerprint;
      final resolved = await csv.categorizeExpenses(parsed);
      expect(resolved.validRows.single.fingerprint, original);
      expect(original, endsWith('|${TransactionType.expense}'));
      final repeated = csv.parse(
        content:
            'Date,Description,Amount,Type\n2026-11-15,Purchase,500,Expense\n',
      );
      expect(repeated.validRows.single.fingerprint, original);
    });
  });

  test('final CSV expense categories are preserved', () {
    for (final category in [
      'Food',
      'Travel',
      'Shopping',
      'Bills',
      'Health',
      'Entertainment',
      'Other',
    ]) {
      final row = service
          .parse(
            content:
                'Date,Description,Amount,Category\n2026-10-10,Purchase,500,$category\n',
          )
          .validRows
          .single;
      final transaction = row.toTransaction();
      expect(transaction.category, category);
      expect(transaction.categorySource, CategorySource.user);
    }
  });

  test(
    'missing, unknown, and legacy CSV expense categories become pending Other',
    () {
      for (final category in [
        '',
        'Unknown',
        'Education',
        'Transfer',
        'Uncategorized',
      ]) {
        final row = service
            .parse(
              content:
                  'Date,Description,Amount,Category\n2026-10-10,Purchase,500,$category\n',
            )
            .validRows
            .single;
        final transaction = row.toTransaction();
        expect(transaction.type, TransactionType.expense);
        expect(transaction.category, 'Other');
        expect(transaction.categorySource, CategorySource.pending);
        expect(
          row.copyWith(selected: false).toTransaction().categorySource,
          CategorySource.pending,
        );
      }
    },
  );

  test('explicit final Income categories are preserved with user source', () {
    for (final category in ['Salary', 'Business']) {
      final row = incomeRow('Dividend credited', category);
      final transaction = row.toTransaction();
      expect(row.category, category);
      expect(transaction.category, category);
      expect(transaction.categorySource, CategorySource.user);
    }
  });

  test(
    'missing and invalid Income categories use description rules with pending source',
    () {
      final cases = <String, String>{
        '': 'Monthly salary credited',
        'Unknown': 'Dividend received',
        'Gift': 'Freelance client payment',
        'Refund': 'Business sales received',
        'Uncategorized': 'Annual performance bonus received',
      };
      for (final entry in cases.entries) {
        final row = incomeRow(entry.value, entry.key);
        final transaction = row.toTransaction();
        expect(transaction.type, TransactionType.income);
        expect(
          transaction.category,
          IncomeCategorizationService().categorize(entry.value),
        );
        expect(transaction.categorySource, CategorySource.pending);
        expect(
          row.category,
          transaction.category,
        ); // Preview and imported category agree.
      }
    },
  );

  test('Income gift/refund and generic descriptions safely become Other', () {
    for (final description in [
      'Birthday gift received',
      'Refund received from store',
      'Payment received',
    ]) {
      final transaction = incomeRow(description, '').toTransaction();
      expect(transaction.category, 'Other');
      expect(transaction.categorySource, CategorySource.pending);
    }
  });

  group('automatic Expense categorization', () {
    const mixedCsv = '''
Date,Description,Amount,Category
2026-10-10,Uber ride to office,500,
2026-10-11,Groceries,700,
2026-10-12,Explicit purchase,300,Shopping
2026-10-13,Explicit other,200,Other
2026-10-14,Salary deposit,,
''';

    test(
      'preserves every valid explicit Expense category without ML',
      () async {
        final ml = _FakeCategorization();
        final csv = CsvImportService(categorizationService: ml);
        final content = [
          'Date,Description,Amount,Category',
          for (final category in [
            'Food',
            'Travel',
            'Shopping',
            'Bills',
            'Health',
            'Entertainment',
            'Other',
          ])
            '2026-10-10,Purchase $category,100,$category',
        ].join('\n');
        final parsed = csv.parse(content: content);
        final categorized = await csv.categorizeExpenses(parsed);

        expect(ml.healthChecks, 0);
        expect(ml.requests, 0);
        expect(categorized.validRows.map((row) => row.category), [
          'Food',
          'Travel',
          'Shopping',
          'Bills',
          'Health',
          'Entertainment',
          'Other',
        ]);
        expect(
          categorized.validRows.map(
            (row) => row.toTransaction().categorySource,
          ),
          everyElement(CategorySource.user),
        );
      },
    );

    test(
      'blank Expense categories use ML and preview matches transaction',
      () async {
        final ml = _FakeCategorization();
        final csv = CsvImportService(categorizationService: ml);
        final parsed = csv.parse(content: mixedCsv);
        final fingerprints = parsed.validRows
            .map((row) => row.fingerprint)
            .toList();
        final categorized = await csv.categorizeExpenses(parsed);
        final expenses = categorized.validRows
            .where((row) => row.type == TransactionType.expense)
            .toList();

        expect(ml.healthChecks, 1);
        expect(ml.requests, 2);
        expect(expenses[0].category, 'Travel');
        expect(expenses[0].resolvedCategorySource, CategorySource.ai);
        expect(expenses[1].category, 'Travel');
        expect(expenses[1].resolvedCategorySource, CategorySource.ai);
        expect(expenses[2].category, 'Shopping');
        expect(expenses[2].resolvedCategorySource, CategorySource.user);
        expect(expenses[3].category, 'Other');
        expect(expenses[3].resolvedCategorySource, CategorySource.user);
        expect(
          categorized.validRows.map((row) => row.fingerprint),
          fingerprints,
        );
        for (final row in categorized.validRows) {
          final transaction = row.toTransaction();
          expect(transaction.category, row.category);
          expect(transaction.categorySource, row.resolvedCategorySource);
        }
        expect(ml.requestedInputs, contains(('Uber ride to office', 500.0)));
        expect(ml.requestedInputs, contains(('Groceries', 700.0)));
      },
    );

    test(
      'ML can return Food and invalid or legacy categories are replaced',
      () async {
        for (final invalid in [
          'Unknown',
          'Education',
          'Transfer',
          'Uncategorized',
        ]) {
          final ml = _FakeCategorization()..predictedCategory = 'Food';
          final csv = CsvImportService(categorizationService: ml);
          final parsed = csv.parse(
            content:
                'Date,Description,Amount,Category\n2026-10-10,Purchase,50,$invalid\n',
          );
          final row = (await csv.categorizeExpenses(parsed)).validRows.single;
          expect(row.category, 'Food');
          expect(row.toTransaction().categorySource, CategorySource.ai);
        }
      },
    );

    test(
      'low confidence, unavailable backend, and invalid responses fall back pending Other',
      () async {
        final scenarios = <_FakeCategorization>[
          _FakeCategorization()..confidence = 0.21,
          _FakeCategorization()..available = false,
          _FakeCategorization()..predictedCategory = 'Not a category',
          _FakeCategorization()..confidence = null,
        ];
        for (final ml in scenarios) {
          final csv = CsvImportService(categorizationService: ml);
          final parsed = csv.parse(
            content: 'Date,Description,Amount\n2026-10-10,Purchase,50\n',
          );
          final row = (await csv.categorizeExpenses(parsed)).validRows.single;
          expect(row.category, 'Other');
          expect(row.needsCategoryReview, isTrue);
          expect(row.toTransaction().categorySource, CategorySource.pending);
        }
      },
    );

    test('categorization timeout falls back to Other pending', () async {
      final ml = _FakeCategorization()
        ..responseGate = Completer<CategorySuggestion?>();
      final csv = CsvImportService(categorizationService: ml);
      final parsed = csv.parse(
        content: 'Date,Description,Amount\n2026-10-10,Purchase,50\n',
      );
      final pending = csv.categorizeExpenses(parsed);
      await Future<void>.delayed(Duration.zero);
      ml.responseGate!.completeError(TimeoutException('test timeout'));
      final row = (await pending).validRows.single;
      expect(row.category, 'Other');
      expect(row.toTransaction().categorySource, CategorySource.pending);
    });

    test(
      'Income rows retain rule categories and never call Expense ML',
      () async {
        final ml = _FakeCategorization();
        final csv = CsvImportService(categorizationService: ml);
        final parsed = csv.parse(
          content:
              'Date,Description,Credit,Category\n2026-10-10,Dividend received,500,\n',
        );
        final categorized = await csv.categorizeExpenses(parsed);
        expect(ml.healthChecks, 0);
        expect(ml.requests, 0);
        expect(categorized.validRows.single.category, 'Investment');
        expect(
          categorized.validRows.single.toTransaction().categorySource,
          CategorySource.pending,
        );
      },
    );

    test(
      'deduplicates normalized descriptions only when amounts also match',
      () async {
        final ml = _FakeCategorization();
        final csv = CsvImportService(categorizationService: ml);
        final parsed = csv.parse(
          content: '''
Date,Description,Amount
2026-10-10, Uber ride to office ,500
2026-10-11,uber   ride TO office,500
2026-10-12,UBER RIDE TO OFFICE,700
''',
        );
        final categorized = await csv.categorizeExpenses(parsed);
        expect(ml.requests, 2);
        expect(ml.requestedInputs.map((input) => input.$2), [500.0, 700.0]);
        expect(categorized.validRows.map((row) => row.category), [
          'Travel',
          'Travel',
          'Travel',
        ]);
      },
    );

    test(
      'large batches stay within bounded concurrency and reuse session results',
      () async {
        final ml = _FakeCategorization();
        final csv = CsvImportService(categorizationService: ml);
        final rows = List.generate(
          18,
          (index) =>
              '2026-10-${(index % 28 + 1).toString().padLeft(2, '0')},Purchase $index,${100 + index}',
        ).join('\n');
        final parsed = csv.parse(content: 'Date,Description,Amount\n$rows');
        await csv.categorizeExpenses(parsed);
        expect(ml.requests, 18);
        expect(ml.maxActiveRequests, lessThanOrEqualTo(3));
        expect(ml.maxActiveRequests, greaterThan(1));
        final mappingReparse = csv.parse(
          content: 'Date,Description,Amount\n2026-10-01,Purchase 0,100',
        );
        await csv.categorizeExpenses(mappingReparse);
        expect(ml.requests, 18);
        expect(ml.healthChecks, 1);
      },
    );

    test(
      'stale categorization result is discarded when run is invalidated',
      () async {
        final ml = _FakeCategorization()
          ..responseGate = Completer<CategorySuggestion?>();
        final csv = CsvImportService(categorizationService: ml);
        final parsed = csv.parse(
          content: 'Date,Description,Amount\n2026-10-10,Purchase,50\n',
        );
        var isCurrent = true;
        final pending = csv.categorizeExpenses(
          parsed,
          shouldContinue: () => isCurrent,
        );
        await Future<void>.delayed(Duration.zero);
        isCurrent = false;
        ml.responseGate!.complete(
          const CategorySuggestion(category: 'Travel', confidence: 0.9),
        );
        final resolved = await pending;
        expect(resolved.validRows.single.category, 'Other');
        expect(
          resolved.validRows.single.toTransaction().categorySource,
          CategorySource.pending,
        );
      },
    );

    test(
      'resetting import session clears deduplication cache and health result',
      () async {
        final ml = _FakeCategorization();
        final csv = CsvImportService(categorizationService: ml);
        final parsed = csv.parse(
          content: 'Date,Description,Amount\n2026-10-10,Purchase,50\n',
        );
        await csv.categorizeExpenses(parsed);
        ml.predictedCategory = 'Food';
        csv.resetCategorizationSession();
        final resolved = await csv.categorizeExpenses(parsed);
        expect(ml.requests, 2);
        expect(ml.healthChecks, 2);
        expect(resolved.validRows.single.category, 'Food');
      },
    );
  });

  group('simple amount CSV', () {
    test('parses a single expense from Date,Description,Amount', () {
      const csv = '''
Date,Description,Amount
2026-10-10,Grocery Store,2500
''';

      final result = service.parse(content: csv);

      expect(result.mapping.dateIndex, 0);
      expect(result.mapping.descriptionIndex, 1);
      expect(result.mapping.amountIndex, 2);
      expect(result.validRows, hasLength(1));
      expect(result.invalidRows, isEmpty);
      expect(result.validRows.single.description, 'Grocery Store');
      expect(result.validRows.single.amount, 2500);
      expect(result.validRows.single.type, TransactionType.expense);
    });
  });

  group('invalid rows', () {
    test('skips invalid dates and amounts but keeps valid expenses', () {
      const csv = '''
Date,Description,Amount
INVALID_DATE,Grocery Store,2000
2026-10-16,Invalid Amount,abc
2026-10-17,Book Store,1500
''';

      final result = service.parse(content: csv);

      expect(result.validRows, hasLength(1));
      expect(result.validRows.single.description, 'Book Store');
      expect(result.validRows.single.amount, 1500);
      expect(
        result.invalidRows.map((row) => row.reason),
        containsAll(['Invalid or missing date.', 'Invalid or missing amount.']),
      );
    });
  });

  group('debit and credit mapping', () {
    test('does not map Credit to Description', () {
      final mapping = service.suggestMapping(const [
        'Date',
        'Description',
        'Debit',
        'Credit',
      ]);

      expect(mapping.dateIndex, 0);
      expect(mapping.descriptionIndex, 1);
      expect(mapping.amountIndex, isNull);
      expect(mapping.debitIndex, 2);
      expect(mapping.creditIndex, 3);
    });

    test('imports debit expenses and credit income together', () {
      const csv = '''
Date,Description,Debit,Credit
2026-10-18,Fuel Station,3000,
2026-10-18,Salary Deposit,,75000
2026-10-19,Internet Bill,2500,
''';

      final result = service.parse(content: csv);

      expect(result.mapping.dateIndex, 0);
      expect(result.mapping.descriptionIndex, 1);
      expect(result.mapping.debitIndex, 2);
      expect(result.mapping.creditIndex, 3);
      expect(result.validRows, hasLength(3));
      expect(result.validRows.map((row) => row.description), [
        'Fuel Station',
        'Salary Deposit',
        'Internet Bill',
      ]);
      expect(result.validRows.map((row) => row.type), [
        TransactionType.expense,
        TransactionType.income,
        TransactionType.expense,
      ]);
      expect(result.invalidRows, isEmpty);
      final income = result.validRows[1].toTransaction();
      expect(income.type, TransactionType.income);
      expect(income.source, TransactionSource.csv);
      expect(income.category, 'Salary');
      expect(income.categorySource, CategorySource.pending);
    });

    test('rejects ambiguous, empty, and malformed debit/credit rows', () {
      const csv = '''
Date,Description,Debit,Credit
2026-10-18,Both,100,200
2026-10-18,Empty,,
2026-10-18,Bad Debit,abc,
2026-10-18,Bad Credit,,abc
''';
      final result = service.parse(content: csv);
      expect(result.validRows, isEmpty);
      expect(result.invalidRows.map((row) => row.reason), [
        contains('Both Debit and Credit'),
        contains('No Debit or Credit'),
        contains('Invalid Debit or Credit'),
        contains('Invalid Debit or Credit'),
      ]);
    });

    test('same-detail debit and credit have different fingerprints', () {
      const csv = '''
Date,Description,Debit,Credit
2026-10-18,Transfer,500,
2026-10-18,Transfer,,500
''';
      final rows = service.parse(content: csv).validRows;
      expect(rows, hasLength(2));
      expect(rows[0].fingerprint, isNot(rows[1].fingerprint));
    });
  });

  group('metadata before header', () {
    test('finds the transaction table after bank statement metadata', () {
      const csv = '''
Statement Information,ABC Bank Account Summary
Opening Balance,85000
Closing Balance,50000
Currency,PKR

Booking Date,Value Date,Doc No,Description,Debit,Credit,Available Balance
04 Oct 2026,04 Oct 2026,ABC123,Example purchase,1200.00,,50000.00
''';

      final result = service.parse(content: csv);

      expect(result.headers[0], 'Booking Date');
      expect(result.mapping.dateIndex, 0);
      expect(result.mapping.descriptionIndex, 3);
      expect(result.mapping.debitIndex, 4);
      expect(result.mapping.creditIndex, 5);
      expect(result.mapping.amountIndex, isNull);
      expect(result.validRows, hasLength(1));
      expect(result.validRows.single.description, 'Example purchase');
      expect(result.validRows.single.amount, 1200);
      expect(result.validRows.single.type, TransactionType.expense);
      expect(result.validRows.single.date, DateTime(2026, 10, 4));
    });
  });

  group('selected file validation', () {
    test('rejects xlsx/xls by name without parsing as CSV', () {
      expect(
        CsvFileValidator.selectionError(
          fileName: 'statement.xlsx',
          bytes: [1, 2, 3],
        ),
        CsvFileValidator.unsupportedWorkbookMessage,
      );
      expect(
        CsvFileValidator.selectionError(
          fileName: 'statement.xls',
          bytes: [1, 2, 3],
        ),
        CsvFileValidator.unsupportedWorkbookMessage,
      );
    });

    test('rejects Excel workbook magic bytes', () {
      expect(
        CsvFileValidator.selectionError(
          fileName: 'Microsoft Excel CSV',
          bytes: [0x50, 0x4B, 0x03, 0x04, 0x00],
        ),
        CsvFileValidator.unsupportedWorkbookMessage,
      );
    });

    test('allows CSV-compatible names including Excel-labelled CSV', () {
      const csv = 'Date,Description,Amount\n2026-10-10,Coffee,250\n';
      expect(
        CsvFileValidator.selectionError(
          fileName: 'Microsoft Excel CSV',
          bytes: csv.codeUnits,
        ),
        isNull,
      );
    });
  });
}
