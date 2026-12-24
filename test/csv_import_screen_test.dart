import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/screens/csv_import_screen.dart';
import 'package:ai_finance_app/services/categorization_service.dart';
import 'package:ai_finance_app/services/csv_import_service.dart';
import 'package:ai_finance_app/services/transaction_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Categorization extends CategorizationService {
  int healthChecks = 0;
  int requests = 0;
  String category = 'Travel';
  double? confidence = 0.9;
  Completer<CategorySuggestion?>? responseGate;

  @override
  Future<bool> isBackendAvailable() async {
    healthChecks++;
    return true;
  }

  @override
  Future<CategorySuggestion?> suggestCategory({
    required String description,
    double? amount,
  }) async {
    requests++;
    final gate = responseGate;
    if (gate != null) return gate.future;
    return CategorySuggestion(category: category, confidence: confidence);
  }
}

class _Transactions implements TransactionService {
  List<FinanceTransaction>? imported;
  int importCalls = 0;

  @override
  Future<TransactionImportResult> importTransactions(
    List<FinanceTransaction> transactions,
  ) async {
    importCalls++;
    imported = transactions;
    return TransactionImportResult(
      imported: transactions.length,
      duplicates: 0,
      skippedDescriptions: const [],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

FilePickerResult _file(String content, {String name = 'statement.csv'}) =>
    FilePickerResult([
      PlatformFile(
        name: name,
        size: utf8.encode(content).length,
        bytes: Uint8List.fromList(utf8.encode(content)),
      ),
    ]);

void main() {
  testWidgets('CSV preview displays resolved ML category and saves same result', (
    tester,
  ) async {
    const csv =
        'Date,Description,Amount,Category\n2026-10-10,Uber ride to office,500,\n';
    final categorization = _Categorization();
    final transactions = _Transactions();
    await tester.pumpWidget(
      MaterialApp(
        home: CsvImportScreen(
          csvService: CsvImportService(categorizationService: categorization),
          transactionService: transactions,
          pickFile: () async => _file(csv),
        ),
      ),
    );

    await tester.tap(find.text('Select CSV file'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Uber ride to office'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Categorizing...'), findsNothing);
    expect(find.textContaining('Travel'), findsOneWidget);
    expect(categorization.requests, 1);
    expect(transactions.importCalls, 0);

    await tester.scrollUntilVisible(
      find.text('Import selected'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Import selected'));
    await tester.pumpAndSettle();
    expect(transactions.importCalls, 1);
    expect(transactions.imported, hasLength(1));
    expect(transactions.imported!.single.category, 'Travel');
    expect(transactions.imported!.single.categorySource, CategorySource.ai);
    expect(categorization.requests, 1); // Confirmation never reruns ML.
  });

  testWidgets('CSV explicit category stays user selected and skips Expense ML', (
    tester,
  ) async {
    const csv =
        'Date,Description,Amount,Category\n2026-10-10,Uber ride to office,500,Shopping\n';
    final categorization = _Categorization();
    final transactions = _Transactions();
    await tester.pumpWidget(
      MaterialApp(
        home: CsvImportScreen(
          csvService: CsvImportService(categorizationService: categorization),
          transactionService: transactions,
          pickFile: () async => _file(csv),
        ),
      ),
    );

    await tester.tap(find.text('Select CSV file'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Uber ride to office'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Shopping'), findsOneWidget);
    expect(categorization.healthChecks, 0);
    expect(categorization.requests, 0);
    await tester.scrollUntilVisible(
      find.text('Import selected'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Import selected'));
    await tester.pumpAndSettle();
    expect(transactions.imported!.single.category, 'Shopping');
    expect(transactions.imported!.single.categorySource, CategorySource.user);
    expect(categorization.requests, 0);
  });

  testWidgets('Type mapping previews and imports Income with rule category', (
    tester,
  ) async {
    const csv =
        'Date,Description,Amount,Type,Category\n2026-11-15,Monthly salary credited,50000,Income,\n';
    final categorization = _Categorization();
    final transactions = _Transactions();
    await tester.pumpWidget(
      MaterialApp(
        home: CsvImportScreen(
          csvService: CsvImportService(categorizationService: categorization),
          transactionService: transactions,
          pickFile: () async => _file(csv),
        ),
      ),
    );

    await tester.tap(find.text('Select CSV file'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Type (optional)'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widgetList<DropdownButtonFormField<int?>>(
            find.byType(DropdownButtonFormField<int?>),
          )
          .last
          .initialValue,
      3,
    );
    await tester.scrollUntilVisible(
      find.text('Monthly salary credited'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Income ·'), findsOneWidget);
    expect(find.textContaining('Salary'), findsOneWidget);
    expect(categorization.requests, 0);
    expect(categorization.healthChecks, 0);

    await tester.scrollUntilVisible(
      find.text('Import selected'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Import selected'));
    await tester.pumpAndSettle();
    expect(transactions.imported, hasLength(1));
    expect(transactions.imported!.single.type, TransactionType.income);
    expect(transactions.imported!.single.category, 'Salary');
    expect(
      transactions.imported!.single.categorySource,
      CategorySource.pending,
    );
    expect(categorization.requests, 0);
  });

  testWidgets(
    'changing Type mapping prevents an old Expense ML result from applying',
    (tester) async {
      const csv = '''
Date,Description,Amount,Type,Transaction Type,Category
2026-11-15,Monthly salary credited,50000,Income,,
''';
      final categorization = _Categorization()
        ..responseGate = Completer<CategorySuggestion?>();
      final transactions = _Transactions();
      await tester.pumpWidget(
        MaterialApp(
          home: CsvImportScreen(
            csvService: CsvImportService(categorizationService: categorization),
            transactionService: transactions,
            pickFile: () async => _file(csv),
          ),
        ),
      );

      await tester.tap(find.text('Select CSV file'));
      await tester.pump();
      await tester.pump();
      expect(categorization.requests, 1);

      await tester.scrollUntilVisible(
        find.text('Type (optional)'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final typeDropdowns = find.byType(DropdownButtonFormField<int?>);
      await tester.tap(typeDropdowns.last);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('4. Type').last);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Monthly salary credited'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Income ·'), findsOneWidget);
      expect(find.textContaining('Salary'), findsOneWidget);
      expect(categorization.requests, 1);

      categorization.responseGate!.complete(
        const CategorySuggestion(category: 'Travel', confidence: 0.99),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Income ·'), findsOneWidget);
      expect(find.textContaining('Salary'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Import selected'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Import selected'));
      await tester.pumpAndSettle();
      expect(transactions.imported!.single.type, TransactionType.income);
      expect(transactions.imported!.single.category, 'Salary');
    },
  );
}
