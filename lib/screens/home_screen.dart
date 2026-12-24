import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';

import '../models/expense_category.dart';
import '../models/finance_transaction.dart';
import '../models/user_profile.dart';
import '../services/auth_service.dart';
import '../services/transaction_service.dart';
import '../services/user_profile_service.dart';
import '../utils/money_format.dart';
import '../widgets/home_notification_button.dart';
import '../widgets/monthly_history_card.dart';
import 'profile_screen.dart';
import 'spending_prediction_screen.dart';
import 'alerts_screen.dart';

Map<String, double> monthlyExpenseCategoryTotals(
  Iterable<FinanceTransaction> transactions,
  DateTime referenceDate,
) {
  final monthStart = DateTime(referenceDate.year, referenceDate.month);
  final nextMonthStart = DateTime(referenceDate.year, referenceDate.month + 1);
  final categories = <String, double>{};
  for (final transaction in transactions) {
    if (!transaction.isExpense ||
        transaction.date.isBefore(monthStart) ||
        !transaction.date.isBefore(nextMonthStart)) {
      continue;
    }
    categories[transaction.category] =
        (categories[transaction.category] ?? 0) + transaction.amount;
  }
  return categories;
}

double monthlyExpenseTotal(
  Iterable<FinanceTransaction> transactions,
  DateTime referenceDate,
) {
  final monthStart = DateTime(referenceDate.year, referenceDate.month);
  final nextMonthStart = DateTime(referenceDate.year, referenceDate.month + 1);
  var total = 0.0;
  for (final transaction in transactions) {
    if (!transaction.isExpense ||
        transaction.date.isBefore(monthStart) ||
        !transaction.date.isBefore(nextMonthStart)) {
      continue;
    }
    total += transaction.amount;
  }
  return total;
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, this.onAlertsPressed});

  final VoidCallback? onAlertsPressed;

  @override
  Widget build(BuildContext context) {
    final authService = AuthService();
    final profileService = UserProfileService();
    final transactionService = TransactionService();
    final user = authService.currentUser;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: user == null
            ? const Center(child: Text('Please sign in to view your finances.'))
            : StreamBuilder<List<FinanceTransaction>>(
                stream: transactionService.watchTransactions(),
                builder: (context, transactionSnapshot) {
                  if (transactionSnapshot.connectionState ==
                          ConnectionState.waiting &&
                      !transactionSnapshot.hasData) {
                    return const Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFF00BFA5),
                      ),
                    );
                  }

                  if (transactionSnapshot.hasError) {
                    final message =
                        transactionSnapshot.error is TransactionServiceException
                        ? (transactionSnapshot.error
                                  as TransactionServiceException)
                              .message
                        : 'Unable to load your transactions right now.';
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(message, textAlign: TextAlign.center),
                      ),
                    );
                  }

                  final transactions =
                      transactionSnapshot.data ?? const <FinanceTransaction>[];
                  final summary = _DashboardSummary.from(transactions);

                  return StreamBuilder<UserProfile?>(
                    stream: profileService.profileStream(user.uid),
                    builder: (context, profileSnapshot) {
                      final name =
                          profileSnapshot.data?.name ??
                          user.displayName ??
                          'there';
                      return _HomeBody(
                        greetingName: name,
                        summary: summary,
                        transactions: transactions,
                        onAlertsPressed: onAlertsPressed,
                      );
                    },
                  );
                },
              ),
      ),
    );
  }
}

class _HomeBody extends StatelessWidget {
  const _HomeBody({
    required this.greetingName,
    required this.summary,
    required this.transactions,
    this.onAlertsPressed,
  });

  final String greetingName;
  final _DashboardSummary summary;
  final List<FinanceTransaction> transactions;
  final VoidCallback? onAlertsPressed;

  @override
  Widget build(BuildContext context) {
    final firstName = greetingName.trim().split(' ').first;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _greeting(),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    firstName,
                    style: const TextStyle(fontSize: 16, color: Colors.grey),
                  ),
                ],
              ),
              Row(
                children: [
                  HomeNotificationButton(
                    onPressed:
                        onAlertsPressed ??
                        () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const AlertsScreen(),
                          ),
                        ),
                  ),
                  GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const ProfileScreen(),
                        ),
                      );
                    },
                    child: const CircleAvatar(
                      backgroundColor: Color(0xFF00BFA5),
                      radius: 18,
                      child: Icon(Icons.person, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF00BFA5), Color(0xFF2196F3)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "This Month's Spending",
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: 8),
                Text(
                  formatPkr(summary.monthExpense),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Text(
                  'Based on your recorded expenses',
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(
                      summary.monthChangePercent == null
                          ? Icons.info_outline
                          : summary.monthChangePercent! <= 0
                          ? Icons.trending_down
                          : Icons.trending_up,
                      color: Colors.white,
                      size: 16,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      summary.monthChangeLabel,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _StatCard(
                  title: "Today's Spending",
                  value: formatPkr(summary.todayExpense),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _StatCard(
                  title: "This Week's Spending",
                  value: formatPkr(summary.weekExpense),
                  valueColor: const Color(0xFF00BFA5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _CategoryChart(summary: summary),
          const SizedBox(height: 24),
          const SpendingPredictionEntry(),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFE3F2FD),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: Color(0xFF2196F3),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.insights,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    summary.insightText,
                    style: const TextStyle(
                      color: Color(0xFF1E88E5),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          MonthlyHistoryCard(transactions: transactions),
        ],
      ),
    );
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) {
      return 'Good Morning!';
    }
    if (hour < 17) {
      return 'Good Afternoon!';
    }
    return 'Good Evening!';
  }
}

class SpendingPredictionEntry extends StatelessWidget {
  const SpendingPredictionEntry({super.key, this.destinationBuilder});

  final WidgetBuilder? destinationBuilder;

  @override
  Widget build(BuildContext context) => Material(
    borderRadius: BorderRadius.circular(20),
    child: Ink(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE0F7F4), Color(0xFFE3F2FD)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFB2DFDB)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder:
                destinationBuilder ?? (_) => const SpendingPredictionScreen(),
          ),
        ),
        child: const Padding(
          padding: EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.insights_outlined, color: Color(0xFF00796B), size: 28),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'AI Spending Prediction',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                        color: Color(0xFF174A62),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 8),
              Text(
                'See your estimated future spending and plan ahead.',
                style: TextStyle(color: Color(0xFF30566B)),
              ),
              SizedBox(height: 12),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'View Prediction',
                    style: TextStyle(
                      color: Color(0xFF00695C),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(width: 4),
                  Icon(Icons.arrow_forward, size: 18, color: Color(0xFF00695C)),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.title, required this.value, this.valueColor});

  final String title;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(color: Colors.grey, fontSize: 12)),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryChart extends StatelessWidget {
  const _CategoryChart({required this.summary});

  final _DashboardSummary summary;

  @override
  Widget build(BuildContext context) {
    final sections = summary.categoryTotals.entries.toList();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Spending Categories',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const Text(
            'This month',
            style: TextStyle(color: Colors.grey, fontSize: 12),
          ),
          const SizedBox(height: 20),
          if (sections.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                'No spending this month yet.',
                style: TextStyle(color: Colors.grey),
              ),
            )
          else
            Row(
              children: [
                SizedBox(
                  height: 120,
                  width: 120,
                  child: PieChart(
                    PieChartData(
                      sectionsSpace: 2,
                      centerSpaceRadius: 30,
                      sections: sections.map((entry) {
                        final category = ExpenseCategories.byName(entry.key);
                        return PieChartSectionData(
                          color: category.color,
                          value: entry.value,
                          title: '',
                          radius: 25,
                        );
                      }).toList(),
                    ),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    children: sections.map((entry) {
                      final category = ExpenseCategories.byName(entry.key);
                      final percent = summary.monthExpense == 0
                          ? 0
                          : (entry.value / summary.monthExpense * 100);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8.0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: category.color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  entry.key,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                            ),
                            Text(
                              '${percent.toStringAsFixed(0)}%',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _DashboardSummary {
  const _DashboardSummary({
    required this.todayExpense,
    required this.weekExpense,
    required this.monthExpense,
    required this.lastMonthExpense,
    required this.categoryTotals,
    required this.weekCount,
  });

  final double todayExpense;
  final double weekExpense;
  final double monthExpense;
  final double lastMonthExpense;
  final Map<String, double> categoryTotals;
  final int weekCount;

  double? get monthChangePercent {
    if (lastMonthExpense <= 0) {
      return null;
    }
    return ((monthExpense - lastMonthExpense) / lastMonthExpense) * 100;
  }

  String get monthChangeLabel {
    final change = monthChangePercent;
    if (change == null) {
      return 'Compared with your recorded expenses';
    }
    final sign = change > 0 ? '+' : '';
    return '$sign${change.toStringAsFixed(0)}% vs last month';
  }

  String get insightText {
    if (weekCount == 0) {
      return 'Add expenses or import transactions to see your weekly spending.';
    }
    return 'You recorded $weekCount expense${weekCount == 1 ? '' : 's'} this week totaling ${formatPkr(weekExpense)}.';
  }

  factory _DashboardSummary.from(List<FinanceTransaction> transactions) {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final weekStart = todayStart.subtract(Duration(days: now.weekday - 1));
    final monthStart = DateTime(now.year, now.month, 1);
    final lastMonthStart = DateTime(now.year, now.month - 1, 1);
    final lastMonthEnd = monthStart;

    var today = 0.0;
    var week = 0.0;
    var lastMonth = 0.0;
    var weekCount = 0;

    for (final transaction in transactions) {
      if (!transaction.isExpense) {
        continue;
      }
      final date = DateTime(
        transaction.date.year,
        transaction.date.month,
        transaction.date.day,
      );
      if (!date.isBefore(todayStart)) {
        today += transaction.amount;
      }
      if (!date.isBefore(weekStart)) {
        week += transaction.amount;
        weekCount += 1;
      }
      if (date.isBefore(lastMonthEnd) && !date.isBefore(lastMonthStart)) {
        lastMonth += transaction.amount;
      }
    }

    return _DashboardSummary(
      todayExpense: today,
      weekExpense: week,
      monthExpense: monthlyExpenseTotal(transactions, now),
      lastMonthExpense: lastMonth,
      categoryTotals: monthlyExpenseCategoryTotals(transactions, now),
      weekCount: weekCount,
    );
  }
}

@visibleForTesting
Widget buildHomeDashboardForTesting(List<FinanceTransaction> transactions) =>
    _HomeBody(
      greetingName: 'Test',
      summary: _DashboardSummary.from(transactions),
      transactions: transactions,
    );
