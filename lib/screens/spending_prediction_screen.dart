import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:intl/intl.dart';

import '../models/finance_transaction.dart';
import '../models/monthly_spending_prediction.dart';
import '../services/spending_prediction_service.dart';
import '../services/transaction_service.dart';
import '../utils/money_format.dart';
import '../utils/monthly_spending_aggregator.dart';

/// Five percent is a display rule for "about the same", not an ML confidence score.
class PredictionTrend {
  const PredictionTrend(this.label, this.insight, this.changePercent);
  final String label;
  final String insight;
  final double? changePercent;

  static PredictionTrend from(double predicted, double? previous) {
    if (previous == null || !previous.isFinite || previous <= 0) {
      return const PredictionTrend(
        'Not available',
        'Keep recording expenses to compare this estimate with recent spending.',
        null,
      );
    }
    final change = (predicted - previous) / previous * 100;
    if (change >= 5) {
      return PredictionTrend(
        '${change.toStringAsFixed(1)}% higher than last month',
        'Your spending is predicted to increase. Consider reviewing non-essential expenses.',
        change,
      );
    }
    if (change <= -5) {
      return PredictionTrend(
        '${change.abs().toStringAsFixed(1)}% lower than last month',
        'Your predicted spending is lower. Maintaining your current habits may help you save.',
        change,
      );
    }
    return PredictionTrend(
      'About the same as last month',
      'Your spending is expected to remain close to last month. Continue monitoring expenses.',
      change,
    );
  }
}

class SpendingPredictionScreen extends StatefulWidget {
  const SpendingPredictionScreen({
    super.key,
    this.predictionService,
    this.transactionLoader,
    this.referenceDate,
  });

  final SpendingPredictionService? predictionService;
  final Future<List<FinanceTransaction>> Function()? transactionLoader;
  final DateTime? referenceDate;

  @override
  State<SpendingPredictionScreen> createState() =>
      _SpendingPredictionScreenState();
}

class _SpendingPredictionScreenState extends State<SpendingPredictionScreen> {
  bool _loading = true;
  MonthlySpendingPrediction? _prediction;
  List<MonthlySpending> _recent = const [];
  PredictionServiceException? _failure;
  String? _otherError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_loading && mounted) setState(() => _loading = true);
    try {
      final transactions =
          await (widget.transactionLoader ??
              TransactionService().getTransactions)();
      final months = MonthlySpendingAggregator.aggregate(
        transactions,
        referenceDate: widget.referenceDate,
      );
      final result =
          await (widget.predictionService ?? SpendingPredictionService())
              .predictFromTransactions(
                transactions,
                referenceDate: widget.referenceDate,
              );
      if (!mounted) return;
      setState(() {
        _prediction = result;
        _recent = months.length <= 3
            ? months
            : months.sublist(months.length - 3);
        _failure = null;
        _otherError = null;
        _loading = false;
      });
    } on PredictionServiceException catch (error) {
      if (!mounted) return;
      setState(() {
        _failure = error;
        _prediction = null;
        _loading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _otherError = 'Unable to load your spending history. Please retry.';
        _prediction = null;
        _loading = false;
      });
    }
  }

  String _monthLabel(String value) {
    final parts = value.split('-');
    if (parts.length != 2) return value;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    if (year == null || month == null || month < 1 || month > 12) return value;
    return DateFormat('MMMM yyyy').format(DateTime(year, month));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF8FAFC),
    appBar: FinanceGradientAppBar(
      title: const Text('Spending Prediction'),
      actions: [
        IconButton(
          tooltip: 'Refresh prediction',
          icon: const Icon(Icons.refresh),
          onPressed: _loading ? null : _load,
        ),
      ],
    ),
    body: _loading
        ? const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Analyzing your spending history...'),
              ],
            ),
          )
        : _prediction != null
        ? _success(_prediction!)
        : _errorState(),
  );

  Widget _errorState() {
    final failure = _failure;
    String title;
    String message;
    if (failure?.kind == PredictionFailureKind.insufficientHistory) {
      title = 'Not Enough Spending History';
      final required = failure?.requiredMonths;
      final available = failure?.availableMonths;
      message =
          'At least ${required ?? 18} completed months are required.'
          '${available == null ? '' : ' You have $available completed months.'}'
          ' Keep recording expenses and try again later.';
    } else if (failure?.code == 'NON_CONSECUTIVE_LATEST_MONTHS') {
      title = 'Prediction Unavailable';
      message =
          'Recent spending history has a missing month, so FinanceAI cannot create a next-month estimate yet.';
    } else if (failure?.kind == PredictionFailureKind.unauthenticated) {
      title = 'Sign In Required';
      message = 'Sign in again to request a spending prediction.';
    } else if (failure?.kind == PredictionFailureKind.network ||
        failure?.kind == PredictionFailureKind.configuration ||
        failure?.kind == PredictionFailureKind.server) {
      title = 'Prediction Service Unavailable';
      message =
          'Prediction is temporarily unavailable. Check your connection and try again.';
    } else {
      title = 'Prediction Unavailable';
      message =
          _otherError ??
          'FinanceAI could not use this spending history for a prediction. Please try again.';
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.insights_outlined,
              size: 48,
              color: Color(0xFF00BFA5),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 18),
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _success(MonthlySpendingPrediction prediction) {
    final previous = _recent.isEmpty ? null : _recent.last.amount;
    final trend = PredictionTrend.from(prediction.predictedSpending, previous);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          color: const Color(0xFF00BFA5),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Predicted Spending',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
                const SizedBox(height: 6),
                Text(
                  _monthLabel(prediction.targetMonth),
                  style: const TextStyle(color: Colors.white70, fontSize: 15),
                ),
                const SizedBox(height: 12),
                Text(
                  formatPkr(prediction.predictedSpending),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  prediction.disclaimer,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _panel(
          'Recent Spending',
          Column(
            children: _recent
                .map(
                  (item) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(_monthLabel(item.month)),
                        Text(formatPkr(item.amount)),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        const SizedBox(height: 16),
        _panel(
          'Monthly Spending Trend',
          SizedBox(
            height: 210,
            child: _SpendingChart(months: _recent, prediction: prediction),
          ),
        ),
        const SizedBox(height: 16),
        _panel(
          'Trend',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                trend.label,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (previous != null)
                Text('Last completed month: ${formatPkr(previous)}'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _panel('Insight', Text(trend.insight)),
        const SizedBox(height: 16),
        _panel(
          'How is this calculated?',
          const Text(
            'This estimate uses your recorded spending from completed months.',
          ),
        ),
      ],
    );
  }

  Widget _panel(String title, Widget content) => Card(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          content,
        ],
      ),
    ),
  );
}

class _SpendingChart extends StatelessWidget {
  const _SpendingChart({required this.months, required this.prediction});
  final List<MonthlySpending> months;
  final MonthlySpendingPrediction prediction;

  @override
  Widget build(BuildContext context) {
    final values = [
      ...months.map((m) => m.amount),
      prediction.predictedSpending,
    ];
    final maximum = values.reduce((a, b) => a > b ? a : b);
    final labels = [...months.map((m) => m.month.substring(5)), 'Est.'];
    return BarChart(
      BarChartData(
        maxY: maximum <= 0 ? 1 : maximum * 1.2,
        borderData: FlBorderData(show: false),
        gridData: const FlGridData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                final index = value.toInt();
                if (index < 0 || index >= labels.length)
                  return const SizedBox.shrink();
                return Text(
                  labels[index],
                  style: const TextStyle(fontSize: 11),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < values.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: values[i],
                  width: 22,
                  color: i == values.length - 1
                      ? const Color(0xFF2196F3)
                      : const Color(0xFF00BFA5),
                  borderRadius: BorderRadius.circular(4),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
