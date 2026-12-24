import 'dart:developer' as developer;
import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:intl/intl.dart';

import '../models/category_budget.dart';
import '../models/finance_transaction.dart';
import '../services/budget_service.dart';
import '../services/budget_alert_evaluator.dart';
import '../services/transaction_service.dart';
import '../utils/budget_calculator.dart';
import '../utils/budget_validator.dart';
import '../utils/money_format.dart';
import '../widgets/budget_card.dart';
import 'add_edit_budget_screen.dart';

class BudgetScreen extends StatefulWidget {
  const BudgetScreen({
    super.key,
    this.budgetService,
    this.transactionService,
    this.budgetAlertEvaluator,
    this.budgetsStream,
    this.transactionsStream,
    this.initialMonth,
  });

  final BudgetService? budgetService;
  final TransactionService? transactionService;
  final BudgetAlertEvaluator? budgetAlertEvaluator;
  final Stream<List<CategoryBudget>>? budgetsStream;
  final Stream<List<FinanceTransaction>>? transactionsStream;
  final DateTime? initialMonth;

  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  late DateTime _month;
  Stream<List<CategoryBudget>>? _budgets;
  Stream<List<FinanceTransaction>>? _transactions;
  String? _connectionError;
  bool _isDeleting = false;

  @override
  void initState() {
    super.initState();
    final now = widget.initialMonth ?? DateTime.now();
    _month = DateTime(now.year, now.month);
    _connect();
  }

  void _connect() {
    _connectionError = null;
    try {
      _budgets =
          widget.budgetsStream ??
          (widget.budgetService ?? BudgetService()).watchBudgets();
      _transactions =
          widget.transactionsStream ??
          (widget.transactionService ?? TransactionService())
              .watchTransactions();
    } catch (error, stack) {
      developer.log(
        'Unable to open budget streams',
        error: error,
        stackTrace: stack,
      );
      _connectionError = error is TransactionServiceException
          ? error.message
          : 'Please sign in to view your budgets.';
    }
  }

  void _retry() => setState(_connect);

  void _changeMonth(int offset) {
    setState(() => _month = BudgetCalculator.shiftMonth(_month, offset));
  }

  void _openForm(List<CategoryBudget> budgets, {CategoryBudget? existing}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddEditBudgetScreen(
          selectedMonth: _month,
          existingBudget: existing,
          existingCategories: budgets.map((budget) => budget.category).toSet(),
          budgetService: widget.budgetService,
        ),
      ),
    );
  }

  Future<void> _delete(CategoryBudget budget) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete budget?'),
        content: Text(
          'Delete ${budget.category} budget for ${DateFormat('MMMM yyyy').format(DateTime(budget.year, budget.month))}? Your transactions will remain.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _isDeleting) return;
    setState(() => _isDeleting = true);
    try {
      await (widget.budgetService ?? BudgetService()).deleteBudget(budget);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Budget deleted. Transactions were kept.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is BudgetServiceException
                  ? error.message
                  : 'Unable to delete this budget. Please try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
  }

  Widget _error(String message, [Object? error]) {
    if (error != null) {
      developer.log(message, name: 'BudgetScreen', error: error);
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: _retry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF8FAFC),
    appBar: FinanceGradientAppBar(title: const Text('Budget')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Previous month',
                onPressed:
                    _month.year == BudgetValidator.minYear && _month.month == 1
                    ? null
                    : () => _changeMonth(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  DateFormat('MMMM yyyy').format(_month),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed:
                    _month.year == BudgetValidator.maxYear && _month.month == 12
                    ? null
                    : () => _changeMonth(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
        Expanded(
          child: _connectionError != null
              ? _error(_connectionError!)
              : StreamBuilder<List<FinanceTransaction>>(
                  stream: _transactions,
                  builder: (context, transactions) {
                    if (transactions.hasError) {
                      return _error(
                        'Unable to load expenses. Please try again.',
                        transactions.error,
                      );
                    }
                    if (!transactions.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return StreamBuilder<List<CategoryBudget>>(
                      stream: _budgets,
                      builder: (context, budgets) {
                        if (budgets.hasError) {
                          return _error(
                            budgets.error is BudgetServiceException
                                ? (budgets.error as BudgetServiceException)
                                      .message
                                : 'Unable to load budgets. Please try again.',
                            budgets.error,
                          );
                        }
                        if (!budgets.hasData) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        final summary = BudgetCalculator.summarize(
                          budgets: budgets.data!,
                          transactions: transactions.data!,
                          month: _month.month,
                          year: _month.year,
                        );
                        final evaluator = widget.budgetAlertEvaluator;
                        if (evaluator != null) {
                          unawaited(evaluator.evaluate(summary.progress));
                        }
                        return _content(summary);
                      },
                    );
                  },
                ),
        ),
      ],
    ),
  );

  Widget _content(MonthlyBudgetSummary summary) {
    final budgets = summary.progress.map((item) => item.budget).toList();
    final allBudgeted = BudgetValidator.selectableCategories.every(
      (category) => budgets.any((budget) => budget.category == category),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      children: [
        Card(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Monthly Summary',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                _summaryRow('Total Budget', summary.totalBudget),
                _summaryRow('Budgeted Spending', summary.budgetedSpending),
                _summaryRow(
                  summary.budgetRemaining < 0
                      ? 'Budgets Exceeded By'
                      : 'Budget Remaining',
                  summary.budgetRemaining.abs(),
                ),
                Text(
                  '${summary.percentageUsed.toStringAsFixed(1)}% of allocated budgets used',
                ),
                const Divider(height: 24),
                _summaryRow(
                  'Total Monthly Spending',
                  summary.totalMonthlySpending,
                ),
                _summaryRow('Unbudgeted Spending', summary.unbudgetedSpending),
                _summaryRow(
                  'Uncategorized Spending',
                  summary.uncategorizedSpending,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Remaining budget includes spending in categories with a budget.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 12),
                Text(
                  '${summary.activeBudgetCount} budgets · ${summary.count(BudgetStatus.nearLimit)} near limit · ${summary.count(BudgetStatus.limitReached)} at limit · ${summary.count(BudgetStatus.exceeded)} over limit',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Category Budgets',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        if (budgets.isEmpty) ...[
          Text('No budgets set for ${DateFormat('MMMM yyyy').format(_month)}.'),
          const SizedBox(height: 8),
          const Text(
            'Create a monthly budget to start tracking your spending.',
          ),
          const SizedBox(height: 16),
        ],
        if (_isDeleting) const LinearProgressIndicator(),
        ...summary.progress.map(
          (progress) => BudgetCard(
            progress: progress,
            onEdit: _isDeleting
                ? null
                : () => _openForm(budgets, existing: progress.budget),
            onDelete: _isDeleting ? null : () => _delete(progress.budget),
          ),
        ),
        if (allBudgeted)
          Text(
            'All categories already have budgets for ${DateFormat('MMMM yyyy').format(_month)}.',
          )
        else
          FilledButton.icon(
            onPressed: _isDeleting ? null : () => _openForm(budgets),
            icon: const Icon(Icons.add),
            label: const Text('Add Budget'),
          ),
      ],
    );
  }

  Widget _summaryRow(String label, double amount) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 12,
      runSpacing: 4,
      children: [
        Text('$label: '),
        Text(
          formatPkr(amount),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}
