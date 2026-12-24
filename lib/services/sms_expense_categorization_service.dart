import '../models/expense_category.dart';
import '../models/finance_transaction.dart';
import 'categorization_service.dart';

/// Applies Expense ML results to already parsed SMS transactions.
///
/// This service never determines transaction type. Income and non-SMS
/// transactions are returned unchanged.
class SmsExpenseCategorizationService {
  SmsExpenseCategorizationService({
    CategorizationService? categorizationService,
  }) : _categorizationService =
           categorizationService ?? CategorizationService();

  final CategorizationService _categorizationService;
  Future<bool>? _backendAvailability;
  Map<String, Future<_CategorizationResult>> _resultCache = {};

  static const defaultConcurrency = 3;

  void resetSession() {
    _backendAvailability = null;
    _resultCache = {};
  }

  Future<List<FinanceTransaction>> categorizeExpenses(
    List<FinanceTransaction> transactions, {
    int maxConcurrent = defaultConcurrency,
    bool Function()? shouldContinue,
  }) async {
    final eligibleIndexes = [
      for (var i = 0; i < transactions.length; i++)
        if (transactions[i].source == TransactionSource.sms &&
            transactions[i].type == TransactionType.expense)
          i,
    ];
    if (eligibleIndexes.isEmpty || !(shouldContinue?.call() ?? true)) {
      return transactions;
    }

    var backendAvailable = false;
    try {
      _backendAvailability ??= _categorizationService.isBackendAvailable();
      backendAvailable = await _backendAvailability!;
    } on Object {
      _backendAvailability = Future<bool>.value(false);
    }
    if (!(shouldContinue?.call() ?? true)) return transactions;

    final inputs = <String, FinanceTransaction>{};
    for (final index in eligibleIndexes) {
      final transaction = transactions[index];
      inputs.putIfAbsent(_cacheKey(transaction), () => transaction);
    }

    final results = <String, _CategorizationResult>{};
    final entries = inputs.entries.toList(growable: false);
    var nextInput = 0;
    final workerCount = maxConcurrent.clamp(1, entries.length).toInt();

    Future<void> worker() async {
      while (shouldContinue?.call() ?? true) {
        if (nextInput >= entries.length) return;
        final entry = entries[nextInput++];
        final transaction = entry.value;
        if (!backendAvailable) {
          results[entry.key] = await _resultCache.putIfAbsent(
            entry.key,
            () async => const _CategorizationResult.fallback(),
          );
          continue;
        }

        try {
          results[entry.key] = await _resultCache.putIfAbsent(
            entry.key,
            () async {
              try {
                final suggestion = await _categorizationService.suggestCategory(
                  description: transaction.description,
                  amount: transaction.amount,
                );
                final confident =
                    suggestion != null &&
                    suggestion.confidence != null &&
                    suggestion.confidence! >= 0.40 &&
                    ExpenseCategories.selectableNames.contains(
                      suggestion.category,
                    );
                if (!confident) return const _CategorizationResult.fallback();
                return _CategorizationResult.success(suggestion.category);
              } on Object {
                return const _CategorizationResult.fallback();
              }
            },
          );
        } on Object {
          results[entry.key] = const _CategorizationResult.fallback();
        }
      }
    }

    await Future.wait(List.generate(workerCount, (_) => worker()));
    if (!(shouldContinue?.call() ?? true)) return transactions;

    final eligibleSet = eligibleIndexes.toSet();
    return [
      for (var i = 0; i < transactions.length; i++)
        if (eligibleSet.contains(i))
          _applyResult(
            transactions[i],
            results[_cacheKey(transactions[i])] ??
                const _CategorizationResult.fallback(),
          )
        else
          transactions[i],
    ];
  }

  String _cacheKey(FinanceTransaction transaction) {
    final description = transaction.description
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();
    return '$description|${transaction.amount}';
  }

  FinanceTransaction _applyResult(
    FinanceTransaction transaction,
    _CategorizationResult result,
  ) => transaction.copyWith(
    category: result.category,
    categorySource: result.categorySource,
  );
}

class _CategorizationResult {
  const _CategorizationResult.success(this.category)
    : categorySource = CategorySource.ai;

  const _CategorizationResult.fallback()
    : category = 'Other',
      categorySource = CategorySource.pending;

  final String category;
  final String categorySource;
}
