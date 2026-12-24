import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/services/categorization_service.dart';
import 'package:ai_finance_app/services/sms_expense_categorization_service.dart';
import 'package:ai_finance_app/services/sms/generic_financial_sms_parser.dart';
import 'package:ai_finance_app/services/sms/sms_transaction_parser.dart';
import 'package:ai_finance_app/utils/transaction_validator.dart';

class _FakeCategorization extends CategorizationService {
  bool available = true;
  int healthChecks = 0;
  int requests = 0;
  int active = 0;
  int maxActive = 0;
  double? confidence = 0.9;
  String category = 'Travel';
  Completer<CategorySuggestion?>? gate;
  final inputs = <(String, double?)>[];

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
    active++;
    if (active > maxActive) maxActive = active;
    inputs.add((description, amount));
    try {
      final pending = gate;
      if (pending != null) return await pending.future;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      return CategorySuggestion(category: category, confidence: confidence);
    } finally {
      active--;
    }
  }
}

FinanceTransaction _transaction(
  String description, {
  String type = TransactionType.expense,
  double amount = 2500,
  String source = TransactionSource.sms,
}) => FinanceTransaction(
  id: '',
  amount: amount,
  description: description,
  category: type == TransactionType.income ? 'Salary' : 'Other',
  date: DateTime(2026, 11, 1),
  type: type,
  source: source,
  categorySource: CategorySource.pending,
  importFingerprint: 'fingerprint-$description-$amount-$type',
);

void main() {
  test(
    'parsed debited-for purpose reaches ML unchanged and preserves metadata',
    () async {
      const body = 'PKR 2500 debited for Uber ride to office';
      final receivedAt = DateTime(2026, 11, 15, 12);
      final parsed = GenericFinancialSmsParser().parse(
        DeviceSmsMessage(body: body, receivedAt: receivedAt),
      );
      final transaction = parsed.toTransaction();
      final originalFingerprint = transaction.importFingerprint;
      final repeatedParse = GenericFinancialSmsParser().parse(
        DeviceSmsMessage(body: body, receivedAt: receivedAt),
      );
      expect(
        repeatedParse.toTransaction().importFingerprint,
        originalFingerprint,
      );
      final fake = _FakeCategorization()..category = 'Travel';
      final resolved = await SmsExpenseCategorizationService(
        categorizationService: fake,
      ).categorizeExpenses([transaction]);

      expect(fake.inputs, [('Uber ride to office', 2500.0)]);
      expect(resolved.single.category, 'Travel');
      expect(resolved.single.categorySource, CategorySource.ai);
      expect(resolved.single.type, TransactionType.expense);
      expect(resolved.single.amount, 2500);
      expect(resolved.single.date, receivedAt);
      expect(resolved.single.rawText, body);
      expect(resolved.single.importFingerprint, originalFingerprint);
      expect(
        originalFingerprint,
        TransactionValidator.fingerprint(
          date: receivedAt,
          amount: 2500,
          description: 'Uber ride to office',
          source: TransactionSource.sms,
        ),
      );

      final uncertain = _FakeCategorization()..confidence = 0.2;
      final fallback = await SmsExpenseCategorizationService(
        categorizationService: uncertain,
      ).categorizeExpenses([transaction]);
      expect(fallback.single.category, 'Other');
      expect(fallback.single.categorySource, CategorySource.pending);
    },
  );

  test(
    'confident predictions apply valid final Expense categories as ai',
    () async {
      for (final (category, confidence) in [
        ('Travel', 0.9),
        ('Food', 0.4),
        ('Entertainment', 0.75),
      ]) {
        final fake = _FakeCategorization()
          ..category = category
          ..confidence = confidence;
        final service = SmsExpenseCategorizationService(
          categorizationService: fake,
        );
        final resolved = await service.categorizeExpenses([
          _transaction('Purchase at $category'),
        ]);
        expect(resolved.single.category, category);
        expect(resolved.single.categorySource, CategorySource.ai);
      }
    },
  );

  test(
    'low/missing confidence and invalid category become Other pending',
    () async {
      for (final fake in [
        _FakeCategorization()..confidence = 0.39,
        _FakeCategorization()..confidence = null,
        _FakeCategorization()..category = 'Education',
      ]) {
        final resolved = await SmsExpenseCategorizationService(
          categorizationService: fake,
        ).categorizeExpenses([_transaction('Purchase')]);
        expect(resolved.single.category, 'Other');
        expect(resolved.single.categorySource, CategorySource.pending);
      }
    },
  );

  test(
    'backend offline and thrown request fall back to Other pending',
    () async {
      final offline = _FakeCategorization()..available = false;
      final offlineService = SmsExpenseCategorizationService(
        categorizationService: offline,
      );
      for (var i = 0; i < 2; i++) {
        final result = await offlineService.categorizeExpenses([
          _transaction('Offline purchase'),
        ]);
        expect(result.single.category, 'Other');
        expect(result.single.categorySource, CategorySource.pending);
      }
      expect(offline.healthChecks, 1);
      expect(offline.requests, 0);

      final timedOut = _FakeCategorization()
        ..gate = Completer<CategorySuggestion?>();
      final timeoutService = SmsExpenseCategorizationService(
        categorizationService: timedOut,
      );
      final pending = timeoutService.categorizeExpenses([
        _transaction('Timed purchase'),
      ]);
      await Future<void>.delayed(Duration.zero);
      timedOut.gate!.completeError(TimeoutException('request timeout'));
      final result = await pending;
      expect(result.single.category, 'Other');
      expect(result.single.categorySource, CategorySource.pending);
      await timeoutService.categorizeExpenses([_transaction('Timed purchase')]);
      expect(timedOut.requests, 1); // fallback is cached for this scan.
    },
  );

  test('Income and non-SMS expenses never call Expense ML', () async {
    final fake = _FakeCategorization();
    final original = [
      _transaction('Monthly salary', type: TransactionType.income),
      _transaction('Manual purchase', source: TransactionSource.manual),
    ];
    final resolved = await SmsExpenseCategorizationService(
      categorizationService: fake,
    ).categorizeExpenses(original);
    expect(fake.healthChecks, 0);
    expect(fake.requests, 0);
    expect(resolved, original);
  });

  test(
    'deduplicates normalized descriptions and amounts in one session',
    () async {
      final fake = _FakeCategorization();
      final service = SmsExpenseCategorizationService(
        categorizationService: fake,
      );
      final result = await service.categorizeExpenses([
        _transaction(' Uber ride to office '),
        _transaction('uber   ride TO office'),
        _transaction('UBER RIDE TO OFFICE', amount: 3500),
      ]);
      expect(fake.healthChecks, 1);
      expect(fake.requests, 2);
      expect(fake.inputs.map((input) => input.$2), [2500.0, 3500.0]);
      expect(result.map((item) => item.category), everyElement('Travel'));
      expect(
        result.map((item) => item.categorySource),
        everyElement(CategorySource.ai),
      );
      await service.categorizeExpenses([
        _transaction('Uber ride to office'),
        _transaction('uber   ride TO office'),
      ]);
      expect(fake.requests, 2); // completed session results are reused.
    },
  );

  test(
    'batches are bounded to three and stale results are discarded',
    () async {
      final fake = _FakeCategorization();
      final service = SmsExpenseCategorizationService(
        categorizationService: fake,
      );
      final batch = List.generate(20, (i) => _transaction('Purchase $i'));
      await service.categorizeExpenses(batch);
      expect(fake.maxActive, lessThanOrEqualTo(3));
      expect(fake.maxActive, greaterThan(1));

      final gated = _FakeCategorization()
        ..gate = Completer<CategorySuggestion?>();
      final gatedService = SmsExpenseCategorizationService(
        categorizationService: gated,
      );
      var current = true;
      final pending = gatedService.categorizeExpenses([
        _transaction('Stale purchase'),
      ], shouldContinue: () => current);
      await Future<void>.delayed(Duration.zero);
      current = false;
      gated.gate!.complete(
        const CategorySuggestion(category: 'Travel', confidence: 0.95),
      );
      final unchanged = await pending;
      expect(unchanged.single.category, 'Other');
      expect(unchanged.single.categorySource, CategorySource.pending);
    },
  );

  test('fingerprints and transaction fields remain unchanged', () async {
    final original = _transaction('Uber ride to office');
    final result = await SmsExpenseCategorizationService(
      categorizationService: _FakeCategorization(),
    ).categorizeExpenses([original]);
    expect(result.single.importFingerprint, original.importFingerprint);
    expect(result.single.amount, original.amount);
    expect(result.single.date, original.date);
    expect(result.single.type, original.type);
    expect(result.single.rawText, original.rawText);
  });
}
