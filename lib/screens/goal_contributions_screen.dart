import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:intl/intl.dart';
import '../models/financial_goal.dart';
import '../models/goal_contribution.dart';
import '../models/finance_transaction.dart';
import '../services/goal_contribution_service.dart';
import '../services/goal_service.dart';
import '../services/transaction_service.dart';
import '../utils/contribution_validator.dart';
import '../utils/goal_saving_plan_calculator.dart';
import '../utils/money_format.dart';
import '../utils/money_input_formatter.dart';
import '../utils/transaction_validator.dart';

class GoalContributionsScreen extends StatefulWidget {
  const GoalContributionsScreen({
    super.key,
    required this.goal,
    this.service,
    this.contributionsStream,
    this.today,
    this.transactionService,
    this.transactionsFuture,
  });
  final FinancialGoal goal;
  final GoalContributionService? service;
  final Stream<List<GoalContribution>>? contributionsStream;
  final DateTime? today;
  final TransactionService? transactionService;
  final Future<List<FinanceTransaction>>? transactionsFuture;
  @override
  State<GoalContributionsScreen> createState() =>
      _GoalContributionsScreenState();
}

class _GoalContributionsScreenState extends State<GoalContributionsScreen> {
  Stream<List<GoalContribution>>? _stream;
  String? _error;
  late Future<List<FinanceTransaction>> _transactions;
  GoalContributionService get _service =>
      widget.service ?? GoalContributionService();
  @override
  void initState() {
    super.initState();
    _connect();
    _transactions =
        widget.transactionsFuture ??
        (widget.contributionsStream != null
            ? Future.value(const <FinanceTransaction>[])
            : (widget.transactionService ?? TransactionService())
                  .getValidTransactionsForSavingPlan());
  }

  void _connect() {
    try {
      _error = null;
      _stream =
          widget.contributionsStream ??
          _service.watchContributions(widget.goal.id);
    } catch (e) {
      _error = e is GoalServiceException
          ? e.message
          : 'Unable to load contributions.';
    }
  }

  Future<void> _add() async {
    String amountText = '';
    DateTime date = widget.today ?? DateTime.now();
    bool saving = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add Contribution'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Amount (PKR)'),
              TextField(
                onChanged: (value) => amountText = value,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: const [MoneyInputFormatter()],
                decoration: const InputDecoration(hintText: 'Enter amount'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        final chosen = await showDatePicker(
                          context: context,
                          initialDate: date,
                          firstDate: DateTime(2000),
                          lastDate: widget.today ?? DateTime.now(),
                        );
                        if (chosen != null) setDialogState(() => date = chosen);
                      },
                icon: const Icon(Icons.calendar_today),
                label: Text(DateFormat('dd MMM yyyy').format(date)),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: saving
                  ? null
                  : () async {
                      final amountError = ContributionValidator.amount(
                        amountText,
                      );
                      final dateError = ContributionValidator.date(
                        date,
                        widget.today ?? DateTime.now(),
                      );
                      if (amountError != null || dateError != null) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(content: Text(amountError ?? dateError!)),
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        await _service.addContribution(
                          widget.goal.id,
                          GoalContribution(
                            id: '',
                            amount: TransactionValidator.parseAmount(
                              amountText,
                            )!,
                            contributedAt: date,
                          ),
                        );
                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext);
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(
                              content: Text(
                                e is GoalServiceException
                                    ? e.message
                                    : 'Unable to save contribution.',
                              ),
                            ),
                          );
                        }
                        if (dialogContext.mounted) {
                          setDialogState(() => saving = false);
                        }
                      }
                    },
              child: Text(saving ? 'Saving…' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _delete(GoalContribution contribution) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete contribution?'),
        content: Text(
          'Delete ${formatPkr(contribution.amount)} from this goal?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _service.deleteContribution(widget.goal.id, contribution.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is GoalServiceException
                  ? e.message
                  : 'Unable to delete contribution.',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: FinanceGradientAppBar(title: Text(widget.goal.name)),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _add,
      icon: const Icon(Icons.add),
      label: const Text('Add Contribution'),
    ),
    body: _error != null
        ? _message(_error!)
        : StreamBuilder<List<GoalContribution>>(
            stream: _stream,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _message(
                  snapshot.error is GoalServiceException
                      ? (snapshot.error as GoalServiceException).message
                      : 'Unable to load contributions.',
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final contributions = snapshot.data!;
              final total = contributions.fold<double>(
                0,
                (sum, item) => sum + item.amount,
              );
              final goal = widget.goal.withContributionTotal(total);
              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Saved: ${formatPkr(goal.currentSaved)}'),
                          Text('Remaining: ${formatPkr(goal.remainingAmount)}'),
                          const SizedBox(height: 10),
                          LinearProgressIndicator(
                            value: goal.displayedProgress,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _SavingPlanSection(
                    goal: goal,
                    transactions: _transactions,
                    now: widget.today ?? DateTime.now(),
                  ),
                  const SizedBox(height: 16),
                  if (contributions.isEmpty)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No contributions yet. Add your first contribution.',
                        ),
                      ),
                    ),
                  for (final contribution in contributions)
                    Card(
                      child: ListTile(
                        title: Text(formatPkr(contribution.amount)),
                        subtitle: Text(
                          DateFormat(
                            'dd MMM yyyy',
                          ).format(contribution.contributedAt),
                        ),
                        trailing: IconButton(
                          tooltip: 'Delete contribution',
                          onPressed: () => _delete(contribution),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
  );
  Widget _message(String message) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message),
        TextButton(
          onPressed: () => setState(_connect),
          child: const Text('Retry'),
        ),
      ],
    ),
  );
}

class _SavingPlanSection extends StatelessWidget {
  const _SavingPlanSection({
    required this.goal,
    required this.transactions,
    required this.now,
  });
  final FinancialGoal goal;
  final Future<List<FinanceTransaction>> transactions;
  final DateTime now;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Saving Plan',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<FinanceTransaction>>(
            future: transactions,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Text('Loading saving plan…');
              }
              if (snapshot.hasError) {
                return const Text(
                  'Unable to load transaction history for the saving plan. Contribution history is still available.',
                );
              }
              final result = GoalSavingPlanCalculator.calculate(
                goal: goal,
                transactions: snapshot.data ?? const [],
                now: now,
              );
              final stateText = switch (result.state) {
                SavingPlanState.completed => 'Goal achieved',
                SavingPlanState.overdue => 'Deadline passed',
                SavingPlanState.onTrack => 'You’re on track',
                SavingPlanState.needsAdjustment => 'Plan needs adjustment',
                SavingPlanState.capacityUnavailable => 'Not enough history yet',
              };
              final stateColor = switch (result.state) {
                SavingPlanState.completed ||
                SavingPlanState.onTrack => const Color(0xFF00897B),
                SavingPlanState.needsAdjustment ||
                SavingPlanState.overdue => Colors.deepOrange.shade700,
                SavingPlanState.capacityUnavailable => Colors.blueGrey.shade700,
              };
              final period =
                  '${DateFormat('MMM').format(result.analysisStartMonth)}–${DateFormat('MMM yyyy').format(result.analysisEndMonth)}';
              final available = result.estimatedAvailableSavingsPerMonth;
              final requiredDisplay = result.requiredMonthlySaving == null
                  ? null
                  : ((result.requiredMonthlySaving! / 10).ceil() * 10)
                        .toDouble();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        result.state == SavingPlanState.completed
                            ? Icons.check_circle
                            : result.state == SavingPlanState.overdue ||
                                  result.state ==
                                      SavingPlanState.needsAdjustment
                            ? Icons.warning_amber_rounded
                            : Icons.info_outline,
                        color: stateColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          stateText,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: stateColor,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (result.requiredMonthlySaving != null) ...[
                    const SizedBox(height: 14),
                    const Text('Save about'),
                    Text(
                      '${formatPkr(requiredDisplay!)} / month',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.bold),
                      softWrap: true,
                    ),
                    Text(
                      'to reach your goal by ${DateFormat('d MMM yyyy').format(goal.targetDate)}',
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (result.state == SavingPlanState.completed)
                    const Text(
                      'You’ve reached your savings target. No additional monthly saving is required.',
                    ),
                  if (result.state == SavingPlanState.overdue)
                    Text(
                      'You still need ${formatPkr(result.remainingAmount)} to reach this goal. The original target date has passed.',
                    ),
                  if (result.state == SavingPlanState.capacityUnavailable)
                    const Text(
                      'Record income in at least 2 recent months to compare this goal with your finances.',
                    ),
                  if (result.state == SavingPlanState.onTrack ||
                      result.state == SavingPlanState.needsAdjustment) ...[
                    const Text(
                      'Your recent finances',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(_availabilityMessage(available!), softWrap: true),
                    const SizedBox(height: 4),
                    Text(
                      'Based on $period',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      result.state == SavingPlanState.onTrack
                          ? 'Your recent recorded surplus may cover this goal\'s monthly saving amount.'
                          : 'Your recent finances don’t currently cover this monthly goal.',
                    ),
                  ],
                  if (result.state == SavingPlanState.capacityUnavailable)
                    Text(
                      'Based on $period',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (result.state != SavingPlanState.completed &&
                      result.state != SavingPlanState.overdue) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Each goal is assessed separately. Your other goals are not included in this estimate.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    ),
  );

  String _availabilityMessage(double amount) {
    final rounded = formatPkr(amount.abs());
    if (amount > 0) {
      return 'You usually had about $rounded per month left after recorded expenses.';
    }
    if (amount < 0) {
      return 'Spending exceeded recorded income by about $rounded per month.';
    }
    return 'Your recorded income and spending were about equal.';
  }
}
