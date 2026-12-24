import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ai_finance_app/models/category_budget.dart';
import 'package:ai_finance_app/utils/budget_validator.dart';

void main() {
  test(
    'deterministic IDs are stable and distinguish month, year and category',
    () {
      String id(String category, int month, int year) =>
          CategoryBudget.documentId(
            category: category,
            month: month,
            year: year,
          );
      expect(id('Food', 10, 2026), '2026_10_Food');
      expect(id('Food', 10, 2026), id('Food', 10, 2026));
      expect({
        id('Food', 10, 2026),
        id('Food', 11, 2026),
        id('Food', 10, 2025),
        id('Travel', 10, 2026),
      }, hasLength(4));
      expect(id('Food / Dining %', 10, 2026), isNot(contains('/')));
      expect(
        id('Food / Dining %', 10, 2026),
        isNot(id('Food %2F Dining %', 10, 2026)),
      );
    },
  );

  for (final text in ['', 'abc', '0', '-500', 'NaN', 'Infinity', '1e999']) {
    test(
      'rejects invalid limit "$text"',
      () => expect(BudgetValidator.validateLimit(text), isNotNull),
    );
  }
  test('accepts positive formatted amounts using existing parser', () {
    expect(BudgetValidator.validateLimit('PKR 20,000.50'), isNull);
  });
  test('validates canonical category and period bounds', () {
    String? validate(String? category, int month, int year) =>
        BudgetValidator.validate(
          category: category,
          limit: 20000,
          month: month,
          year: year,
        );
    expect(validate('Food', 10, 2026), isNull);
    for (final category in [null, '', 'Uncategorized', 'Food & Dining']) {
      expect(validate(category, 10, 2026), isNotNull);
    }
    expect(validate('Food', 0, 2026), isNotNull);
    expect(validate('Food', 13, 2026), isNotNull);
    expect(validate('Food', 10, 1999), isNotNull);
    expect(validate('Food', 10, 2101), isNotNull);
    expect(
      BudgetValidator.validate(
        category: 'Food',
        limit: double.nan,
        month: 10,
        year: 2026,
      ),
      isNotNull,
    );
    expect(
      BudgetValidator.selectableCategories,
      isNot(contains('Uncategorized')),
    );
  });

  test('new budgets allow exactly seven categories while stored legacy budgets load', () {
    expect(BudgetValidator.selectableCategories, [
      'Food', 'Travel', 'Shopping', 'Bills', 'Health', 'Entertainment', 'Other',
    ]);
    for (final category in BudgetValidator.selectableCategories) {
      expect(BudgetValidator.validate(category: category, limit: 100, month: 10, year: 2026), isNull);
    }
    for (final category in ['Education', 'Transfer', 'Uncategorized']) {
      expect(BudgetValidator.validate(category: category, limit: 100, month: 10, year: 2026), isNotNull);
      final stored = CategoryBudget.fromMap(CategoryBudget.documentId(category: category, month: 10, year: 2026), {
        'category': category, 'limit': 100, 'month': 10, 'year': 2026,
      });
      expect(stored.category, category);
    }
  });

  test('model preserves stored fields and parses Firestore timestamps', () {
    final created = DateTime(2026, 10, 1);
    final updated = DateTime(2026, 10, 2);
    final result = CategoryBudget.fromMap('2026_10_Food', {
      'id': 'ignored-field',
      'category': 'Food',
      'limit': 20000,
      'month': 10,
      'year': 2026,
      'createdAt': Timestamp.fromDate(created),
      'updatedAt': Timestamp.fromDate(updated),
    });
    expect(result.id, '2026_10_Food');
    expect(result.category, 'Food');
    expect(result.limit, 20000);
    expect(result.month, 10);
    expect(result.year, 2026);
    expect(result.createdAt, created);
    expect(result.updatedAt, updated);
    final stored = result.toCreateMap();
    expect(
      stored.keys,
      unorderedEquals([
        'category',
        'limit',
        'month',
        'year',
        'createdAt',
        'updatedAt',
      ]),
    );
    expect(stored['category'], 'Food');
    expect(stored['limit'], 20000);
    expect(stored['month'], 10);
    expect(stored['year'], 2026);
    expect(stored['createdAt'], isA<FieldValue>());
    expect(stored['updatedAt'], isA<FieldValue>());
    expect(
      result.copyWith(limit: 25000).toUpdateMap().keys,
      unorderedEquals(['limit', 'updatedAt']),
    );
    expect(result.copyWith(limit: 25000).deterministicId, result.id);
  });

  test(
    'malformed stored budgets fail clearly instead of showing invalid arithmetic',
    () {
      expect(
        () => CategoryBudget.fromMap('bad', {
          'category': 'Food',
          'limit': 0,
          'month': 10,
          'year': 2026,
        }),
        throwsFormatException,
      );
    },
  );
}
