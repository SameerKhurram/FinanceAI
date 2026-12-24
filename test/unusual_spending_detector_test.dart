import 'package:flutter_test/flutter_test.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/services/unusual_spending_detector.dart';

void main() {
  final detector = UnusualSpendingDetector();
  final date = DateTime(2026, 11, 21);

  List<Map<String, dynamic>> history(
    List<num> amounts, {
    String category = 'Food',
    String type = TransactionType.expense,
    DateTime? dateOverride,
  }) => amounts.indexed
      .map(
        (entry) => <String, dynamic>{
          'id': 'old-${entry.$1}',
          'amount': entry.$2,
          'category': category,
          'type': type,
          'date': dateOverride ?? date.subtract(Duration(days: entry.$1 + 1)),
        },
      )
      .toList();

  FinanceTransaction expense({
    double amount = 5000,
    String category = 'Food',
    String type = TransactionType.expense,
  }) => FinanceTransaction(
    id: 'current',
    amount: amount,
    description: '',
    category: category,
    date: date,
    type: type,
  );

  test('requires exactly five valid previous expenses', () {
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000),
        history: history([1000, 1200, 1500, 1800, 2000]),
      ),
      isTrue,
    );
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000),
        history: history([1000, 1200, 1500, 1800]),
      ),
      isFalse,
    );
  });

  test('allows more than five history records', () {
    expect(
      detector.isUnusual(
        transaction: expense(amount: 6000),
        history: history([1000, 1200, 1500, 1800, 2000, 2500, 3000]),
      ),
      isTrue,
    );
  });

  test('includes the exact 90 day boundary and excludes older records', () {
    final records = [
      ...history([1000, 1000, 1000, 1000, 1000]),
      ...history([
        10000,
      ], dateOverride: date.subtract(const Duration(days: 90))),
      ...history([
        100000,
      ], dateOverride: date.subtract(const Duration(days: 91))),
    ];
    expect(
      detector.isUnusual(transaction: expense(amount: 5000), history: records),
      isTrue,
    );
  });

  test('compares only same normalized category', () {
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000, category: ' food '),
        history: history([1000, 1000, 1000, 1000, 1000], category: 'Food'),
      ),
      isTrue,
    );
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000),
        history: history([1000, 1000, 1000, 1000, 1000], category: 'Travel'),
      ),
      isFalse,
    );
  });

  test('uses median for odd and even history counts', () {
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000),
        history: history([1000, 2000, 3000, 4000, 5000]),
      ),
      isFalse,
    );
    expect(
      detector.isUnusual(
        transaction: expense(amount: 6000),
        history: history([1000, 2000, 3000, 4000, 5000]),
      ),
      isTrue,
    );
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000),
        history: history([1000, 1000, 3000, 3000, 3000, 3000]),
      ),
      isFalse,
    );
    expect(
      detector.isUnusual(
        transaction: expense(amount: 6000),
        history: history([1000, 1000, 3000, 3000, 3000, 3000]),
      ),
      isTrue,
    );
  });

  test('requires both twice median and PKR 5000 thresholds', () {
    final baseline = history([1000, 1200, 1500, 1800, 2000]);
    expect(
      detector.isUnusual(transaction: expense(amount: 5000), history: baseline),
      isTrue,
    );
    expect(
      detector.isUnusual(transaction: expense(amount: 4999), history: baseline),
      isFalse,
    );
    expect(
      detector.isUnusual(transaction: expense(amount: 2500), history: baseline),
      isFalse,
    );
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000),
        history: history([2500, 2500, 2500, 2500, 2500]),
      ),
      isTrue,
    );
  });

  test('excludes income and invalid history and current expense', () {
    final valid = history([1000, 1000, 1000, 1000]);
    final records = [
      ...valid,
      ...history([1000], type: TransactionType.income),
      {
        'id': 'invalid',
        'amount': double.nan,
        'category': 'Food',
        'type': 'expense',
        'date': date,
      },
      {
        'id': 'current',
        'amount': 1,
        'category': 'Food',
        'type': 'expense',
        'date': date,
      },
    ];
    expect(
      detector.isUnusual(transaction: expense(amount: 5000), history: records),
      isFalse,
    );
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000, type: TransactionType.income),
        history: history([1000, 1000, 1000, 1000, 1000]),
      ),
      isFalse,
    );
    expect(
      detector.isUnusual(
        transaction: expense(amount: double.infinity),
        history: history([1000, 1000, 1000, 1000, 1000]),
      ),
      isFalse,
    );
  });

  test('ignores future-dated history records', () {
    expect(
      detector.isUnusual(
        transaction: expense(amount: 5000),
        history: history([
          1000,
          1000,
          1000,
          1000,
          1000,
        ], dateOverride: date.add(const Duration(days: 1))),
      ),
      isFalse,
    );
  });
}
