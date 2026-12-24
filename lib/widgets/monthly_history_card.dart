import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/finance_transaction.dart';
import '../utils/money_format.dart';
import '../utils/monthly_income_expense_history.dart';

class MonthlyHistoryCard extends StatefulWidget {
  const MonthlyHistoryCard({
    super.key,
    required this.transactions,
    this.referenceDate,
    this.isLoading = false,
    this.hasError = false,
  });

  final List<FinanceTransaction> transactions;
  final DateTime? referenceDate;
  final bool isLoading;
  final bool hasError;

  @override
  State<MonthlyHistoryCard> createState() => _MonthlyHistoryCardState();
}

class _MonthlyHistoryCardState extends State<MonthlyHistoryCard> {
  static const _teal = Color(0xFF00796B);
  static const _blue = Color(0xFF1565C0);
  late MonthlyIncomeExpenseHistory _history;
  late DateTime _selected;
  late DateTime _currentMonth;

  DateTime get _now => widget.referenceDate ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _currentMonth = MonthlyIncomeExpenseHistory.monthOf(_now);
    _history = MonthlyIncomeExpenseHistory.fromTransactions(
      widget.transactions,
      now: _now,
    );
    _selected = _history.lastCompletedMonth;
  }

  @override
  void didUpdateWidget(covariant MonthlyHistoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.transactions, widget.transactions) ||
        MonthlyIncomeExpenseHistory.monthOf(_now) != _currentMonth) {
      final wasLatest = _selected == _history.lastCompletedMonth;
      _currentMonth = MonthlyIncomeExpenseHistory.monthOf(_now);
      _history = MonthlyIncomeExpenseHistory.fromTransactions(
        widget.transactions,
        now: _now,
      );
      if (wasLatest || !_history.navigationMonths.contains(_selected)) {
        _selected = _history.lastCompletedMonth;
      }
    }
  }

  String _monthLabel(DateTime month) => DateFormat('MMMM yyyy').format(month);

  String? _comparison() {
    final previous = DateTime(_selected.year, _selected.month - 1);
    final currentTotals = _history.byMonth[_selected];
    final previousTotals = _history.byMonth[previous];
    if (currentTotals == null) return null;
    if (currentTotals.invalidAmountCount > 0 ||
        (previousTotals?.invalidAmountCount ?? 0) > 0) {
      return 'Expense comparison is unavailable because some amounts are invalid.';
    }
    if (previousTotals == null) {
      return 'No transactions were recorded in ${_monthLabel(previous)} for comparison.';
    }
    if (previousTotals.expenses <= 0) {
      return 'No positive expenses were recorded in ${_monthLabel(previous)} for a percentage comparison.';
    }
    final change = _history.expenseChangePercent(_selected);
    if (change == null) return null;
    if (change == 0) {
      return 'Expenses were unchanged compared with ${_monthLabel(previous)}.';
    }
    final magnitude = change.abs();
    final percent = magnitude < 1
        ? magnitude.toStringAsFixed(1)
        : magnitude.toStringAsFixed(0);
    return 'Expenses ${change > 0 ? 'increased' : 'decreased'} by $percent% compared with ${_monthLabel(previous)}.';
  }

  @override
  Widget build(BuildContext context) {
    final months = _history.navigationMonths;
    final index = months.indexOf(_selected);
    final totals = _history.byMonth[_selected];
    final comparison = _comparison();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Monthly History',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'Your income and expenses over time.',
            style: TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              IconButton(
                tooltip: 'Previous available month',
                onPressed: !widget.isLoading && !widget.hasError && index > 0
                    ? () => setState(() => _selected = months[index - 1])
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  _monthLabel(_selected),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: 'Next available month',
                onPressed:
                    !widget.isLoading &&
                        !widget.hasError &&
                        index >= 0 &&
                        index < months.length - 1
                    ? () => setState(() => _selected = months[index + 1])
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (widget.isLoading)
            const Center(child: CircularProgressIndicator())
          else if (widget.hasError)
            const Text('Unable to load monthly history. Please try again.')
          else if (totals == null)
            Text(
              _history.byMonth.isEmpty
                  ? 'No completed months with transactions yet.'
                  : 'No transactions recorded for ${_monthLabel(_selected)}.',
              style: const TextStyle(color: Colors.black54),
            )
          else ...[
            _AmountLine(
              label: 'Total Income',
              amount: totals.income,
              color: _teal,
            ),
            _AmountLine(
              label: 'Total Expenses',
              amount: totals.expenses,
              color: _blue,
            ),
            const Divider(),
            _AmountLine(
              label: 'Income minus Expenses',
              amount: totals.net,
              color: Colors.black87,
            ),
            if (totals.invalidAmountCount > 0)
              const Text('Some records have invalid amounts and are excluded.'),
            if (comparison != null) ...[
              const SizedBox(height: 12),
              Text(comparison, style: const TextStyle(color: _blue)),
            ] else if (totals.invalidAmountCount == 0)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Expense comparison is unavailable for the previous month.',
                  style: TextStyle(color: Colors.black54),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _AmountLine extends StatelessWidget {
  const _AmountLine({
    required this.label,
    required this.amount,
    required this.color,
  });

  final String label;
  final double amount;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(flex: 3, child: Text(label)),
        const SizedBox(width: 8),
        Flexible(
          flex: 2,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              formatPkr(amount),
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    ),
  );
}
