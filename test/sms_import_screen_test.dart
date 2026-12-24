import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/screens/sms_import_screen.dart';
import 'package:ai_finance_app/services/categorization_service.dart';
import 'package:ai_finance_app/services/sms_expense_categorization_service.dart';
import 'package:ai_finance_app/services/sms/sms_transaction_parser.dart';
import 'package:ai_finance_app/services/sms_inbox_service.dart';
import 'package:ai_finance_app/services/transaction_service.dart';
import 'package:ai_finance_app/utils/transaction_validator.dart';
import 'package:ai_finance_app/utils/sms_transaction_identity.dart';

class _FakeSmsInboxService extends SmsInboxService {
  _FakeSmsInboxService(this.messages);

  List<ParsedSmsTransaction> messages;

  @override
  bool get isPlatformSupported => true;

  @override
  Future<PermissionStatus> requestPermission() async =>
      PermissionStatus.granted;

  @override
  Future<List<ParsedSmsTransaction>> readFinancialMessages({
    int maxCount = 200,
    Duration lookback = const Duration(days: 30),
  }) async => messages;
}

class _FakeCategorization extends CategorizationService {
  bool available = true;
  int healthChecks = 0;
  int requests = 0;
  String category = 'Travel';
  double? confidence = 0.9;
  Completer<CategorySuggestion?>? gate;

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
    final pending = gate;
    if (pending != null) return pending.future;
    return CategorySuggestion(category: category, confidence: confidence);
  }
}

ParsedSmsTransaction _message({
  required String description,
  required String type,
  String body = 'original message',
  bool valid = true,
}) => ParsedSmsTransaction(
  rawMessage: DeviceSmsMessage(body: body, receivedAt: DateTime(2026, 11, 1)),
  isFinancial: true,
  amount: valid ? 3000 : null,
  date: valid ? DateTime(2026, 11, 1) : null,
  description: valid ? description : null,
  type: valid ? type : null,
  validationError: valid
      ? null
      : 'Could not determine whether this is income or expense.',
);

String _fingerprint(ParsedSmsTransaction sms) =>
    sms.toTransaction().importFingerprint!;

Future<void> _openReview(
  WidgetTester tester, {
  required List<ParsedSmsTransaction> messages,
  Set<String> existing = const {},
  Set<String> existingSmsIdentities = const {},
  SmsExpenseCategorizationService? categorizationService,
  Future<TransactionImportResult> Function(List<FinanceTransaction>)? onImport,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute<void>(
                builder: (_) => SmsImportScreen(
                  smsService: _FakeSmsInboxService(messages),
                  categorizationService:
                      categorizationService ??
                      SmsExpenseCategorizationService(
                        categorizationService: _FakeCategorization(),
                      ),
                  findExistingFingerprints: (values) async =>
                      values.where(existing.contains).toSet(),
                  findExistingImportDuplicates: (transactions) async =>
                      transactions
                          .where(
                            (transaction) =>
                                SmsTransactionIdentity.matchesExisting(
                                  transaction,
                                  fingerprints: existing,
                                  smsIdentities: existingSmsIdentities,
                                ),
                          )
                          .map((transaction) => transaction.importFingerprint)
                          .whereType<String>()
                          .toSet(),
                  importTransactions:
                      onImport ??
                      (_) async => const TransactionImportResult(
                        imported: 0,
                        duplicates: 0,
                        skippedDescriptions: [],
                      ),
                ),
              ),
            ),
            child: const Text('Open review'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open review'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Scan SMS messages'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Expense ML category preview matches saved category and source', (
    tester,
  ) async {
    final expense = _message(
      description: 'Uber ride to office',
      type: TransactionType.expense,
    );
    final fake = _FakeCategorization()..category = 'Travel';
    List<FinanceTransaction>? imported;
    await _openReview(
      tester,
      messages: [expense],
      categorizationService: SmsExpenseCategorizationService(
        categorizationService: fake,
      ),
      onImport: (items) async {
        imported = items;
        return const TransactionImportResult(
          imported: 1,
          duplicates: 0,
          skippedDescriptions: [],
        );
      },
    );

    expect(find.textContaining('expense · Travel'), findsOneWidget);
    expect(fake.healthChecks, 1);
    expect(fake.requests, 1);
    await tester.tap(find.text('Save selected'));
    await tester.pumpAndSettle();
    expect(imported!.single.category, 'Travel');
    expect(imported!.single.categorySource, CategorySource.ai);
    expect(imported!.single.importFingerprint, _fingerprint(expense));
    expect(fake.requests, 1);
  });

  testWidgets('uncertain Expense preview shows Review and remains importable', (
    tester,
  ) async {
    final expense = _message(
      description: 'Unknown merchant purchase',
      type: TransactionType.expense,
    );
    final fake = _FakeCategorization()..available = false;
    List<FinanceTransaction>? imported;
    await _openReview(
      tester,
      messages: [expense],
      categorizationService: SmsExpenseCategorizationService(
        categorizationService: fake,
      ),
      onImport: (items) async {
        imported = items;
        return const TransactionImportResult(
          imported: 1,
          duplicates: 0,
          skippedDescriptions: [],
        );
      },
    );
    expect(find.textContaining('Other · Review'), findsOneWidget);
    await tester.tap(find.text('Save selected'));
    await tester.pumpAndSettle();
    expect(imported!.single.category, 'Other');
    expect(imported!.single.categorySource, CategorySource.pending);
    expect(fake.requests, 0);
  });

  testWidgets('new valid income and expense are selectable by default', (
    tester,
  ) async {
    final income = _message(
      description: 'Salary',
      type: TransactionType.income,
    );
    final expense = _message(
      description: 'Groceries',
      type: TransactionType.expense,
    );
    await _openReview(tester, messages: [income, expense]);

    final rows = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(rows.map((row) => row.value), [true, true]);
    expect(rows.every((row) => row.onChanged != null), isTrue);
    expect((rows.first.subtitle! as Text).style, isNull);
    expect((rows.first.subtitle! as Text).data, contains('income · Salary'));
  });

  testWidgets(
    'mixed SMS scan categorizes only Expense and saves both results',
    (tester) async {
      final salary = _message(
        description: 'Monthly salary credited',
        type: TransactionType.income,
      );
      final expense = _message(
        description: 'Uber ride to office',
        type: TransactionType.expense,
      );
      final fake = _FakeCategorization()..category = 'Travel';
      List<FinanceTransaction>? imported;
      await _openReview(
        tester,
        messages: [salary, expense],
        categorizationService: SmsExpenseCategorizationService(
          categorizationService: fake,
        ),
        onImport: (items) async {
          imported = items;
          return const TransactionImportResult(
            imported: 2,
            duplicates: 0,
            skippedDescriptions: [],
          );
        },
      );
      expect(find.textContaining('income · Salary'), findsOneWidget);
      expect(find.textContaining('expense · Travel'), findsOneWidget);
      expect(fake.healthChecks, 1);
      expect(fake.requests, 1);
      await tester.tap(find.text('Save selected'));
      await tester.pumpAndSettle();
      expect(imported!.map((transaction) => transaction.type), [
        TransactionType.income,
        TransactionType.expense,
      ]);
      expect(imported!.map((transaction) => transaction.category), [
        'Salary',
        'Travel',
      ]);
      expect(imported!.map((transaction) => transaction.categorySource), [
        CategorySource.pending,
        CategorySource.ai,
      ]);
    },
  );

  testWidgets(
    'imported income and expense are labeled disabled and unselected',
    (tester) async {
      final income = _message(
        description: 'Salary',
        type: TransactionType.income,
      );
      final expense = _message(
        description: 'Groceries',
        type: TransactionType.expense,
      );
      await _openReview(
        tester,
        messages: [income, expense],
        existing: {_fingerprint(income), _fingerprint(expense)},
      );

      expect(find.text('Already imported'), findsNWidgets(2));
      final duplicateText = find.text('Already imported').first;
      expect(
        tester.widget<Text>(duplicateText).style?.color,
        Theme.of(tester.element(duplicateText)).colorScheme.primary,
      );
      final rows = tester.widgetList<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(rows.map((row) => row.value), [false, false]);
      expect(rows.every((row) => row.onChanged == null), isTrue);
      expect(
        find.text('All valid SMS transactions have already been imported.'),
        findsOneWidget,
      );
      var importCalled = false;
      // A separate app instance verifies the empty selection cannot be sent
      // to the import operation.
      await tester.pumpWidget(const SizedBox.shrink());
      await _openReview(
        tester,
        messages: [income, expense],
        existing: {_fingerprint(income), _fingerprint(expense)},
        onImport: (_) async {
          importCalled = true;
          return const TransactionImportResult(
            imported: 0,
            duplicates: 0,
            skippedDescriptions: [],
          );
        },
      );
      await tester.tap(find.text('Save selected'));
      await tester.pumpAndSettle();
      expect(importCalled, isFalse);
    },
  );

  testWidgets('mixed review imports only the newly selected transaction', (
    tester,
  ) async {
    final fresh = _message(
      description: 'New salary',
      type: TransactionType.income,
    );
    final duplicate = _message(
      description: 'Old salary',
      type: TransactionType.income,
    );
    List<FinanceTransaction>? imported;
    await _openReview(
      tester,
      messages: [fresh, duplicate],
      existing: {_fingerprint(duplicate)},
      onImport: (items) async {
        imported = items;
        return const TransactionImportResult(
          imported: 1,
          duplicates: 0,
          skippedDescriptions: [],
        );
      },
    );

    final rows = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(rows.first.value, isTrue);
    expect(rows.first.onChanged, isNotNull);
    expect(rows.last.value, isFalse);
    expect(rows.last.onChanged, isNull);
    await tester.tap(find.text('Save selected'));
    await tester.pumpAndSettle();
    expect(imported?.map((item) => item.description), ['New salary']);
  });

  testWidgets('scan excludes SMS duplicated under the old parsed description', (
    tester,
  ) async {
    const raw = 'PKR 2500 debited for Uber ride to office';
    final historicalParse = _message(
      description: 'Debit transaction',
      type: TransactionType.expense,
      body: raw,
    );
    final improvedParse = _message(
      description: 'Uber ride to office',
      type: TransactionType.expense,
      body: raw,
    );
    expect(
      historicalParse.toTransaction().importFingerprint,
      isNot(improvedParse.toTransaction().importFingerprint),
    );
    final oldIdentity = SmsTransactionIdentity.fromTransaction(
      historicalParse.toTransaction(),
    )!;

    await _openReview(
      tester,
      messages: [improvedParse],
      existingSmsIdentities: {oldIdentity},
    );

    final row = tester.widget<CheckboxListTile>(find.byType(CheckboxListTile));
    expect(row.value, isFalse);
    expect(row.onChanged, isNull);
    expect(
      find.text('All valid SMS transactions have already been imported.'),
      findsOneWidget,
    );
  });

  testWidgets('ambiguous SMS remains disabled with its validation message', (
    tester,
  ) async {
    final ambiguous = _message(description: '', type: '', valid: false);
    await _openReview(tester, messages: [ambiguous]);

    expect(
      find.text('Could not determine whether this is income or expense.'),
      findsOneWidget,
    );
    final validationText = find.text(
      'Could not determine whether this is income or expense.',
    );
    expect(
      tester.widget<Text>(validationText).style?.color,
      Theme.of(tester.element(validationText)).colorScheme.error,
    );
    final row = tester.widget<CheckboxListTile>(find.byType(CheckboxListTile));
    expect(row.value, isFalse);
    expect(row.onChanged, isNull);
    expect(
      find.text('All valid SMS transactions have already been imported.'),
      findsNothing,
    );
  });

  testWidgets('Income uses local rules and duplicate or invalid SMS skips ML', (
    tester,
  ) async {
    final salary = _message(
      description: 'Monthly salary credited',
      type: TransactionType.income,
    );
    final investment = _message(
      description: 'Dividend received',
      type: TransactionType.income,
    );
    final duplicateExpense = _message(
      description: 'Already imported Uber',
      type: TransactionType.expense,
    );
    final invalid = _message(description: '', type: '', valid: false);
    final fake = _FakeCategorization();
    await _openReview(
      tester,
      messages: [salary, investment, duplicateExpense, invalid],
      existing: {_fingerprint(duplicateExpense)},
      categorizationService: SmsExpenseCategorizationService(
        categorizationService: fake,
      ),
    );

    expect(find.textContaining('income · Salary'), findsOneWidget);
    expect(find.textContaining('income · Investment'), findsOneWidget);
    expect(find.text('Already imported'), findsOneWidget);
    expect(fake.healthChecks, 0);
    expect(fake.requests, 0);
  });

  testWidgets('refresh invalidates an in-flight Expense result', (
    tester,
  ) async {
    final inbox = _FakeSmsInboxService([
      _message(description: 'Old purchase', type: TransactionType.expense),
    ]);
    final fake = _FakeCategorization()..gate = Completer<CategorySuggestion?>();
    final categorizer = SmsExpenseCategorizationService(
      categorizationService: fake,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SmsImportScreen(
          smsService: inbox,
          categorizationService: categorizer,
          findExistingFingerprints: (_) async => <String>{},
          importTransactions: (_) async => const TransactionImportResult(
            imported: 0,
            duplicates: 0,
            skippedDescriptions: [],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Scan SMS messages'));
    await tester.pump();
    await tester.pump();
    expect(fake.requests, 1);

    inbox.messages = [
      _message(
        description: 'Monthly salary credited',
        type: TransactionType.income,
      ),
    ];
    await tester.tap(find.text('Scan SMS messages'));
    await tester.pumpAndSettle();
    expect(find.text('Monthly salary credited'), findsOneWidget);
    expect(find.textContaining('income · Salary'), findsOneWidget);
    fake.gate!.complete(
      const CategorySuggestion(category: 'Travel', confidence: 0.99),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('income · Salary'), findsOneWidget);
    expect(fake.requests, 1);
  });

  testWidgets(
    'selection changes discard stale results and reuse the session result',
    (tester) async {
      final fake = _FakeCategorization()
        ..gate = Completer<CategorySuggestion?>();
      await tester.pumpWidget(
        MaterialApp(
          home: SmsImportScreen(
            smsService: _FakeSmsInboxService([
              _message(
                description: 'Selection race purchase',
                type: TransactionType.expense,
              ),
            ]),
            categorizationService: SmsExpenseCategorizationService(
              categorizationService: fake,
            ),
            findExistingFingerprints: (_) async => <String>{},
          ),
        ),
      );
      await tester.tap(find.text('Scan SMS messages'));
      await tester.pump();
      await tester.pump();
      expect(fake.requests, 1);

      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).onChanged!(
        false,
      );
      await tester.pump();
      fake.gate!.complete(
        const CategorySuggestion(category: 'Travel', confidence: 0.99),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Other · Review'), findsOneWidget);
      expect(fake.requests, 1);

      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).onChanged!(
        true,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('expense · Travel'), findsOneWidget);
      expect(fake.requests, 1);
    },
  );

  testWidgets(
    'leaving the screen prevents an in-flight result from updating UI',
    (tester) async {
      final fake = _FakeCategorization()
        ..gate = Completer<CategorySuggestion?>();
      var importCalled = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => SmsImportScreen(
                      smsService: _FakeSmsInboxService([
                        _message(
                          description: 'Pending purchase',
                          type: TransactionType.expense,
                        ),
                      ]),
                      categorizationService: SmsExpenseCategorizationService(
                        categorizationService: fake,
                      ),
                      findExistingFingerprints: (_) async => <String>{},
                      importTransactions: (_) async {
                        importCalled = true;
                        return const TransactionImportResult(
                          imported: 1,
                          duplicates: 0,
                          skippedDescriptions: [],
                        );
                      },
                    ),
                  ),
                ),
                child: const Text('Open SMS'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open SMS'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan SMS messages'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Categorizing expenses...'), findsOneWidget);
      Navigator.of(tester.element(find.byType(SmsImportScreen))).pop();
      await tester.pumpAndSettle();
      fake.gate!.complete(
        const CategorySuggestion(category: 'Travel', confidence: 0.99),
      );
      await tester.pumpAndSettle();
      expect(importCalled, isFalse);
    },
  );

  test('test fingerprints use the existing transaction fingerprint helper', () {
    final sms = _message(description: 'Salary', type: TransactionType.income);
    expect(
      _fingerprint(sms),
      TransactionValidator.fingerprint(
        date: DateTime(2026, 11, 1),
        amount: 3000,
        description: 'Salary',
        source: TransactionSource.sms,
      ),
    );
  });
}
