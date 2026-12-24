import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/expense_category.dart';
import 'package:ai_finance_app/models/income_category.dart';
import 'package:ai_finance_app/screens/add_expense_screen.dart';
import 'package:ai_finance_app/services/categorization_service.dart';
import 'package:ai_finance_app/services/transaction_service.dart';
import 'package:ai_finance_app/utils/transaction_validator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';

class _Transactions implements TransactionService {
  FinanceTransaction? saved;
  int writes = 0;
  bool fail = false;
  Completer<void>? gate;
  @override
  Future<String> addTransaction(FinanceTransaction transaction) async {
    writes++;
    await gate?.future;
    if (fail) throw const TransactionServiceException('Save failed');
    saved = transaction;
    return 'new';
  }

  @override
  Future<void> updateTransaction(FinanceTransaction transaction) async {
    writes++;
    await gate?.future;
    if (fail) throw const TransactionServiceException('Update failed');
    saved = transaction;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Categories extends CategorizationService {
  int suggestions = 0;
  int healthChecks = 0;
  List<bool> availabilityResults = [true];
  String suggestedCategory = 'Food';
  double? confidence = 0.9;
  final responses = <Completer<CategorySuggestion?>>[];
  int responseIndex = 0;
  final descriptions = <String>[];
  @override
  Future<bool> isBackendAvailable() async {
    final result =
        availabilityResults[healthChecks < availabilityResults.length
            ? healthChecks
            : availabilityResults.length - 1];
    healthChecks++;
    return result;
  }

  @override
  Future<CategorySuggestion?> suggestCategory({
    required String description,
    double? amount,
  }) async {
    suggestions++;
    descriptions.add(description);
    if (responseIndex < responses.length) {
      return responses[responseIndex++].future;
    }
    return CategorySuggestion(
      category: suggestedCategory,
      confidence: confidence,
    );
  }
}

FinanceTransaction _existing(String type, String category) =>
    FinanceTransaction(
      id: 'existing',
      amount: 50,
      description: 'Old',
      category: category,
      date: DateTime(2026, 10, 1),
      type: type,
    );

Future<void> _show(
  WidgetTester tester,
  _Transactions service,
  _Categories categories, {
  FinanceTransaction? existing,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AddExpenseScreen(
        transactionService: service,
        categorizationService: categories,
        existingTransaction: existing,
      ),
    ),
  );
  await tester.pump();
}

Future<void> _fill(WidgetTester tester, String category) async {
  await tester.enterText(find.byType(TextField).at(0), '150000');
  await tester.enterText(find.byType(TextField).at(1), 'October Salary');
  tester.testTextInput.hide();
  await _chooseCategory(tester, category);
}

Future<void> _openCategorySelector(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Change').last);
  await tester.tap(find.text('Change').last);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _chooseCategory(WidgetTester tester, String category) async {
  await _openCategorySelector(tester);
  await tester.ensureVisible(find.text(category).last);
  await tester.tap(find.text(category).last);
  await tester.pumpAndSettle();
}

Future<void> _tapCategoryOption(WidgetTester tester, String category) async {
  await tester.ensureVisible(find.text(category).last);
  await tester.tap(find.text(category).last);
  await tester.pumpAndSettle();
}

String? _categoryValue(WidgetTester tester) {
  final value = tester
      .widget<Text>(find.byKey(const ValueKey('category-value')))
      .data!;
  return value == 'Not selected' ? null : value;
}

void main() {
  testWidgets(
    'redesigned form keeps its key controls usable on a small screen',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);

      await _show(tester, _Transactions(), _Categories());
      expect(find.text('Enter amount'), findsOneWidget);
      expect(find.byType(SegmentedButton<String>), findsOneWidget);
      final segmentRect = tester.getRect(find.byType(SegmentedButton<String>));
      expect(segmentRect.width, greaterThanOrEqualTo(320));
      expect(
        tester.widget<TextField>(find.byType(TextField).first).keyboardType,
        const TextInputType.numberWithOptions(decimal: true),
      );

      await tester.enterText(find.byType(TextField).at(1), 'Small screen test');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save Transaction'));
      await tester.pumpAndSettle();
      final saveRect = tester.getRect(find.text('Save Transaction'));
      expect(saveRect.bottom, lessThanOrEqualTo(380));
    },
  );

  testWidgets('compact date row opens the existing date picker', (
    tester,
  ) async {
    await _show(tester, _Transactions(), _Categories());
    expect(find.byKey(const ValueKey('transaction-date-row')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('transaction-date-row')));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
  });

  testWidgets('category selector contains exactly the final seven choices', (
    tester,
  ) async {
    await _show(tester, _Transactions(), _Categories());
    await _openCategorySelector(tester);
    final options = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title as Text).data)
        .whereType<String>()
        .toList();
    expect(options, [
      'Food',
      'Travel',
      'Shopping',
      'Bills',
      'Health',
      'Entertainment',
      'Other',
      'Not selected',
    ]);
    expect(ExpenseCategories.selectableNames, [
      'Food',
      'Travel',
      'Shopping',
      'Bills',
      'Health',
      'Entertainment',
      'Other',
    ]);
  });

  testWidgets(
    'income dropdown contains exactly six final categories plus clearing option',
    (tester) async {
      await _show(
        tester,
        _Transactions(),
        _Categories(),
        existing: _existing(TransactionType.income, 'Salary'),
      );
      await _openCategorySelector(tester);
      final options = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((tile) => (tile.title as Text).data)
          .whereType<String>()
          .toList();
      expect(IncomeCategories.selectableNames, [
        'Salary',
        'Freelance',
        'Business',
        'Investment',
        'Bonus',
        'Other',
      ]);
      expect(options, [...IncomeCategories.selectableNames, 'Not selected']);
      expect(IncomeCategories.selectableNames, isNot(contains('Gift')));
      expect(IncomeCategories.selectableNames, isNot(contains('Refund')));
    },
  );

  for (final entry in {
    'monthly salary credited': 'Salary',
    'freelance client payment': 'Freelance',
    'business sales received': 'Business',
    'dividend received': 'Investment',
    'performance bonus received': 'Bonus',
    'birthday gift received': 'Other',
    'refund received from store': 'Other',
    'payment received': 'Other',
  }.entries) {
    testWidgets(
      'Income description automatically selects ${entry.value}: ${entry.key}',
      (tester) async {
        final categories = _Categories();
        await _show(tester, _Transactions(), categories);
        await tester.tap(find.text('Income').first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(1), entry.key);
        await tester.tap(find.byType(TextField).at(0));
        await tester.pumpAndSettle();
        expect(_categoryValue(tester), entry.value);
        expect(find.text('Automatically categorized'), findsOneWidget);
        expect(categories.healthChecks, 0);
        expect(categories.suggestions, 0);
      },
    );
  }

  testWidgets(
    'Income automatic result does not overwrite a manual category choice',
    (tester) async {
      await _show(tester, _Transactions(), _Categories());
      await tester.tap(find.text('Income').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).at(1),
        'monthly salary credited',
      );
      await _openCategorySelector(tester);
      await _tapCategoryOption(tester, 'Business');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      expect(_categoryValue(tester), 'Business');
      expect(find.textContaining('Use '), findsNothing);
      expect(find.text("I'll choose"), findsNothing);
    },
  );

  testWidgets(
    'Income auto category clears on description change and type switch',
    (tester) async {
      await _show(tester, _Transactions(), _Categories());
      await tester.tap(find.text('Income').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), 'monthly salary');
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      expect(_categoryValue(tester), 'Salary');
      await tester.enterText(find.byType(TextField).at(1), 'unknown deposit');
      await tester.pump();
      expect(_categoryValue(tester), isNull);
      await tester.tap(find.text('Expense').first);
      await tester.pumpAndSettle();
      expect(_categoryValue(tester), isNull);
    },
  );

  testWidgets(
    'automatically selected Income keeps the manual source convention',
    (tester) async {
      final service = _Transactions();
      await _show(tester, service, _Categories());
      await tester.tap(find.text('Income').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), '1200');
      await tester.enterText(find.byType(TextField).at(1), 'monthly salary');
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save Transaction'));
      await tester.tap(find.text('Save Transaction'));
      await tester.pump();
      expect(service.saved?.category, 'Salary');
      expect(service.saved?.categorySource, CategorySource.user);
    },
  );

  testWidgets('Not selected clears Income category and blocks saving', (
    tester,
  ) async {
    final service = _Transactions();
    await _show(
      tester,
      service,
      _Categories(),
      existing: _existing(TransactionType.income, 'Salary'),
    );
    await _openCategorySelector(tester);
    await _tapCategoryOption(tester, 'Not selected');
    await tester.pumpAndSettle();
    expect(_categoryValue(tester), isNull);
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.pump();
    expect(service.writes, 0);
    expect(find.text('Please select a category.'), findsWidgets);
  });

  for (final legacy in ['Gift', 'Refund', 'Uncategorized']) {
    testWidgets(
      'legacy Income $legacy stays visible and requires an explicit replacement',
      (tester) async {
        final service = _Transactions();
        await _show(
          tester,
          service,
          _Categories(),
          existing: _existing(TransactionType.income, legacy),
        );
        expect(_categoryValue(tester), isNull);
        expect(find.textContaining('Previously: $legacy.'), findsOneWidget);
        await tester.ensureVisible(find.text('Save Changes'));
        await tester.tap(find.text('Save Changes'));
        await tester.pump();
        expect(service.writes, 0);
        await _openCategorySelector(tester);
        await _tapCategoryOption(tester, 'Other');
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save Changes'));
        await tester.tap(find.text('Save Changes'));
        await tester.pump();
        expect(service.saved?.category, 'Other');
      },
    );
  }

  testWidgets('normal expense edit loads and can change its category', (
    tester,
  ) async {
    final service = _Transactions();
    await _show(
      tester,
      service,
      _Categories(),
      existing: _existing(TransactionType.expense, 'Food'),
    );
    expect(_categoryValue(tester), 'Food');
    await _openCategorySelector(tester);
    await _tapCategoryOption(tester, 'Other');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.pump();
    expect(service.saved?.category, 'Other');
  });

  testWidgets('Not selected clears category and validation still blocks save', (
    tester,
  ) async {
    final service = _Transactions();
    await _show(
      tester,
      service,
      _Categories(),
      existing: _existing(TransactionType.expense, 'Food'),
    );
    await _openCategorySelector(tester);
    await _tapCategoryOption(tester, 'Not selected');
    await tester.pumpAndSettle();
    expect(_categoryValue(tester), isNull);
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.pump();
    expect(service.writes, 0);
    expect(find.text('Please select a category.'), findsWidgets);
  });

  testWidgets('automatic ML category can be cleared with Not selected', (
    tester,
  ) async {
    final categories = _Categories();
    await _show(tester, _Transactions(), categories);
    await tester.enterText(find.byType(TextField).at(1), 'KFC dinner');
    await tester.tap(find.byType(TextField).at(0));
    await tester.pumpAndSettle();
    expect(_categoryValue(tester), 'Food');
    expect(_categoryValue(tester), 'Food');
    await _openCategorySelector(tester);
    await _tapCategoryOption(tester, 'Not selected');
    await tester.pumpAndSettle();
    expect(_categoryValue(tester), isNull);
  });

  for (final legacy in ['Education', 'Transfer', 'Uncategorized']) {
    testWidgets(
      'legacy $legacy expense requires a final choice before saving',
      (tester) async {
        final service = _Transactions();
        await _show(
          tester,
          service,
          _Categories(),
          existing: _existing(TransactionType.expense, legacy),
        );
        expect(_categoryValue(tester), isNull);
        expect(find.textContaining('Previously: $legacy.'), findsOneWidget);
        expect(service.writes, 0);
        await tester.ensureVisible(find.text('Save Changes'));
        await tester.tap(find.text('Save Changes'));
        await tester.pump();
        expect(service.writes, 0);
        await tester.ensureVisible(find.text('Change').last);
        await _openCategorySelector(tester);
        await _tapCategoryOption(tester, 'Other');
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save Changes'));
        await tester.tap(find.text('Save Changes'));
        await tester.pump();
        expect(service.saved?.category, 'Other');
      },
    );
  }

  testWidgets(
    'expense checks availability on blur and falls back if unavailable',
    (tester) async {
      final categories = _Categories()..availabilityResults = [false];
      await _show(tester, _Transactions(), categories);
      expect(categories.healthChecks, 0);
      await tester.enterText(
        find.byType(TextField).at(1),
        'Uber ride to office',
      );
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      expect(categories.healthChecks, 1);
      expect(categories.descriptions, isEmpty);
      expect(_categoryValue(tester), 'Other');
      expect(categories.suggestions, 0);
    },
  );

  testWidgets('expense ML automatically selects category on description blur', (
    tester,
  ) async {
    final categories = _Categories();
    await _show(tester, _Transactions(), categories);
    await tester.enterText(find.byType(TextField).at(1), 'KFC dinner');
    await tester.tap(find.byType(TextField).at(0));
    await tester.pumpAndSettle();
    expect(categories.descriptions, ['KFC dinner']);
    expect(_categoryValue(tester), 'Food');
    expect(find.text('AI suggestion'), findsOneWidget);
    expect(find.textContaining('Use '), findsNothing);
    await tester.tap(find.byType(TextField).at(1));
    await tester.tap(find.byType(TextField).at(0));
    await tester.pump();
    expect(categories.suggestions, 1);
  });

  testWidgets('confident ML category is saved with ai source', (tester) async {
    final service = _Transactions();
    final categories = _Categories()
      ..suggestedCategory = 'Travel'
      ..confidence = 0.798;
    await _show(tester, service, categories);
    await tester.enterText(find.byType(TextField).at(0), '150');
    await tester.enterText(find.byType(TextField).at(1), 'Uber ride to office');
    await tester.tap(find.byType(TextField).at(0));
    await tester.pumpAndSettle();
    expect(_categoryValue(tester), 'Travel');
    await tester.ensureVisible(find.text('Save Transaction'));
    await tester.tap(find.text('Save Transaction'));
    await tester.pump();
    expect(service.saved?.category, 'Travel');
    expect(service.saved?.categorySource, CategorySource.ai);
  });

  testWidgets('category card shows Categorizing while Expense ML is pending', (
    tester,
  ) async {
    final categories = _Categories()
      ..responses.add(Completer<CategorySuggestion?>());
    await _show(tester, _Transactions(), categories);
    await tester.enterText(find.byType(TextField).at(1), 'Uber ride');
    await tester.tap(find.byType(TextField).at(0));
    await tester.pump();
    expect(find.text('Categorizing...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    categories.responses.first.complete(
      const CategorySuggestion(category: 'Travel', confidence: 0.9),
    );
    await tester.pumpAndSettle();
    expect(find.text('AI suggestion'), findsOneWidget);
    expect(_categoryValue(tester), 'Travel');
  });

  testWidgets(
    'low confidence and unavailable backend safely select Other pending',
    (tester) async {
      final lowConfidence = _Categories()..confidence = 0.21;
      final lowConfidenceTransactions = _Transactions();
      await _show(tester, lowConfidenceTransactions, lowConfidence);
      await tester.enterText(
        find.byType(TextField).at(1),
        'Donation to charity',
      );
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      expect(_categoryValue(tester), 'Other');
      expect(find.text('Review category'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(0), '75');
      await tester.ensureVisible(find.text('Save Transaction'));
      await tester.tap(find.text('Save Transaction'));
      await tester.pump();
      expect(
        lowConfidenceTransactions.saved?.categorySource,
        CategorySource.pending,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      final service = _Transactions();
      final unavailable = _Categories()..availabilityResults = [false];
      await _show(tester, service, unavailable);
      await tester.pump();
      await tester.enterText(find.byType(TextField).at(1), 'Any purchase');
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      expect(unavailable.suggestions, 0);
      expect(_categoryValue(tester), 'Other');
      await tester.enterText(find.byType(TextField).at(0), '50');
      await tester.ensureVisible(find.text('Save Transaction'));
      await tester.tap(find.text('Save Transaction'));
      await tester.pump();
      expect(service.saved?.categorySource, CategorySource.pending);
    },
  );

  testWidgets(
    'Not selected is an explicit choice and prevents auto reselection',
    (tester) async {
      final categories = _Categories();
      await _show(tester, _Transactions(), categories);
      await tester.enterText(find.byType(TextField).at(1), 'Monthly salary');
      await _openCategorySelector(tester);
      await _tapCategoryOption(tester, 'Not selected');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      expect(_categoryValue(tester), isNull);
      expect(
        categories.suggestions,
        1,
      ); // Focus loss may start before the clear action.
    },
  );

  testWidgets(
    'type switch preserves an explicit category valid for both types',
    (tester) async {
      await _show(tester, _Transactions(), _Categories());
      await _openCategorySelector(tester);
      await _tapCategoryOption(tester, 'Other');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Income').first);
      await tester.tap(find.text('Income').first);
      await tester.pumpAndSettle();
      expect(_categoryValue(tester), 'Other');
    },
  );

  testWidgets('explicit Not selected remains clear across a type switch', (
    tester,
  ) async {
    final categories = _Categories();
    await _show(tester, _Transactions(), categories);
    await _openCategorySelector(tester);
    await _tapCategoryOption(tester, 'Not selected');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Income').first);
    await tester.tap(find.text('Income').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'monthly salary');
    await tester.tap(find.byType(TextField).at(0));
    await tester.pumpAndSettle();
    expect(_categoryValue(tester), isNull);
    expect(categories.suggestions, 0);
  });

  testWidgets('stale ML response cannot overwrite a newer description result', (
    tester,
  ) async {
    final categories = _Categories()
      ..responses.addAll([
        Completer<CategorySuggestion?>(),
        Completer<CategorySuggestion?>(),
      ]);
    await _show(tester, _Transactions(), categories);
    await tester.enterText(find.byType(TextField).at(1), 'first description');
    await tester.tap(find.byType(TextField).at(0));
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(1), 'second description');
    await tester.tap(find.byType(TextField).at(0));
    await tester.pump();
    categories.responses[0].complete(
      const CategorySuggestion(category: 'Travel', confidence: 0.9),
    );
    await tester.pump();
    expect(_categoryValue(tester), isNull);
    categories.responses[1].complete(
      const CategorySuggestion(category: 'Bills', confidence: 0.9),
    );
    await tester.pumpAndSettle();
    expect(_categoryValue(tester), 'Bills');
  });

  testWidgets('manual category choice wins over an in-flight ML result', (
    tester,
  ) async {
    final categories = _Categories()
      ..responses.add(Completer<CategorySuggestion?>());
    await _show(tester, _Transactions(), categories);
    await tester.enterText(find.byType(TextField).at(1), 'KFC dinner');
    await tester.tap(find.byType(TextField).at(0));
    await tester.pump();
    await _openCategorySelector(tester);
    await _tapCategoryOption(tester, 'Travel');
    await tester.pumpAndSettle();
    categories.responses.first.complete(
      const CategorySuggestion(category: 'Food', confidence: 0.9),
    );
    await tester.pumpAndSettle();
    expect(_categoryValue(tester), 'Travel');
  });

  testWidgets(
    'editing a transaction does not auto recategorize its description',
    (tester) async {
      final categories = _Categories();
      await _show(
        tester,
        _Transactions(),
        categories,
        existing: _existing(TransactionType.expense, 'Travel'),
      );
      await tester.enterText(find.byType(TextField).at(1), 'KFC dinner');
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      expect(_categoryValue(tester), 'Travel');
      expect(categories.suggestions, 0);
    },
  );

  testWidgets(
    'blank and income descriptions never request expense suggestions',
    (tester) async {
      final categories = _Categories();
      await _show(tester, _Transactions(), categories);
      await tester.enterText(find.byType(TextField).at(1), '   ');
      await tester.tap(find.byType(TextField).at(0));
      await tester.pump();
      expect(categories.suggestions, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await _show(
        tester,
        _Transactions(),
        categories,
        existing: _existing(TransactionType.income, 'Salary'),
      );
      await _openCategorySelector(tester);
      expect(find.text('Not selected'), findsOneWidget);
      expect(find.text('Gift'), findsNothing);
      await _tapCategoryOption(tester, 'Not selected');
      await tester.enterText(find.byType(TextField).at(1), 'October Salary');
      await tester.tap(find.byType(TextField).at(0));
      await tester.pump();
      expect(categories.suggestions, 0);
    },
  );

  testWidgets(
    'changing description clears stale automatic category and requests again',
    (tester) async {
      final categories = _Categories();
      await _show(tester, _Transactions(), categories);
      await tester.enterText(find.byType(TextField).at(1), 'KFC dinner');
      await tester.tap(find.byType(TextField).at(0));
      await tester.pumpAndSettle();
      expect(_categoryValue(tester), 'Food');
      await tester.enterText(find.byType(TextField).at(1), 'Uber ride');
      await tester.pump();
      expect(_categoryValue(tester), isNull);
      await tester.tap(find.byType(TextField).at(0));
      await tester.pump();
      expect(categories.descriptions, ['KFC dinner', 'Uber ride']);
    },
  );

  test('model recognizes both types and preserves missing-type fallback', () {
    expect(_existing(TransactionType.expense, 'Food').isExpense, isTrue);
    expect(_existing(TransactionType.expense, 'Food').isIncome, isFalse);
    expect(_existing(TransactionType.income, 'Salary').isIncome, isTrue);
    expect(TransactionType.isValid('abc'), isFalse);
    final legacy = FinanceTransaction.fromMap('id', {
      'amount': 20,
      'description': 'Old',
      'category': 'Food',
      'date': DateTime(2026, 10, 1),
    });
    expect(legacy.isExpense, isTrue);
    expect(
      _existing(TransactionType.income, 'Salary').toCreateMap()['type'],
      'income',
    );
  });

  test('amount validation rejects zero, negative, nonfinite, and text', () {
    for (final value in ['0', '-1', 'NaN', 'Infinity', 'abc']) {
      expect(
        TransactionValidator.validate(
          amountText: value,
          description: 'x',
          category: 'Food',
          date: DateTime.now(),
        ).isValid,
        isFalse,
      );
    }
  });

  testWidgets('expense and income save with their respective categories', (
    tester,
  ) async {
    final service = _Transactions();
    final categories = _Categories();
    await _show(tester, service, categories);
    await _fill(tester, 'Food');
    await tester.ensureVisible(find.text('Save Transaction'));
    await tester.tap(find.text('Save Transaction'));
    await tester.pump();
    expect(service.saved?.type, TransactionType.expense);
    expect(service.saved?.category, 'Food');
    expect(service.saved?.source, TransactionSource.manual);
    final expenseSuggestions = categories.suggestions;

    await tester.ensureVisible(find.text('Income').first);
    await tester.tap(find.text('Income').first);
    await tester.pumpAndSettle();
    await _fill(tester, 'Salary');
    await tester.ensureVisible(find.byType(TextField).at(1));
    await tester.tap(find.byType(TextField).at(1));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.ensureVisible(find.text('Save Transaction'));
    await tester.tap(find.text('Save Transaction'));
    await tester.pump();
    expect(service.saved?.type, TransactionType.income);
    expect(service.saved?.category, 'Salary');
    expect(categories.suggestions, expenseSuggestions);
  });

  testWidgets(
    'editing income initializes income and type switches clear category',
    (tester) async {
      final service = _Transactions();
      final categories = _Categories();
      await _show(
        tester,
        service,
        categories,
        existing: _existing(TransactionType.income, 'Salary'),
      );
      expect(find.text('Salary'), findsOneWidget);
      await tester.tap(find.text('Expense').first);
      await tester.pumpAndSettle();
      expect(find.text('Salary'), findsNothing);
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pump();
      expect(service.saved, isNull);
      await _fill(tester, 'Food');
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pump();
      expect(service.saved?.type, TransactionType.expense);
    },
  );

  testWidgets('editing expense clears category on income switch', (
    tester,
  ) async {
    final service = _Transactions();
    await _show(
      tester,
      service,
      _Categories(),
      existing: _existing(TransactionType.expense, 'Food'),
    );
    expect(find.text('Food'), findsOneWidget);
    await tester.tap(find.text('Income').first);
    await tester.pumpAndSettle();
    expect(find.text('Food'), findsNothing);
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.pump();
    expect(service.saved, isNull);
  });

  testWidgets(
    'successful save clears loading and blocks duplicate submissions',
    (tester) async {
      final service = _Transactions()..gate = Completer<void>();
      await _show(tester, service, _Categories());
      await _fill(tester, 'Food');
      await tester.ensureVisible(find.text('Save Transaction'));
      await tester.tap(find.text('Save Transaction'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final loadingButton = tester
          .widgetList<ElevatedButton>(find.byType(ElevatedButton))
          .firstWhere((button) => button.onPressed == null);
      expect(loadingButton.onPressed, isNull);
      expect(service.writes, 1);
      service.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(service.writes, 1);
    },
  );

  testWidgets('failed save clears loading and shows service error', (
    tester,
  ) async {
    final failed = _Transactions()..fail = true;
    await _show(tester, failed, _Categories());
    await _fill(tester, 'Food');
    await tester.ensureVisible(find.text('Save Transaction'));
    await tester.tap(find.text('Save Transaction'));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Save failed'), findsOneWidget);
  });

  testWidgets('successful income edit pops route and finishes saving', (
    tester,
  ) async {
    final service = _Transactions();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AddExpenseScreen(
                    transactionService: service,
                    categorizationService: _Categories(),
                    existingTransaction: _existing(
                      TransactionType.income,
                      'Salary',
                    ),
                  ),
                ),
              ),
              child: const Text('Open edit'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open edit'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
    expect(find.text('Open edit'), findsOneWidget);
    expect(service.saved?.type, TransactionType.income);
  });
}
