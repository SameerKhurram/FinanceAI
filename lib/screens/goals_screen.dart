import 'dart:async';
import 'dart:developer' as developer;
import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:intl/intl.dart';
import '../models/financial_goal.dart';
import '../models/goal_contribution.dart';
import '../services/goal_contribution_service.dart';
import '../services/goal_service.dart';
import '../services/goal_reminder_evaluator.dart';
import '../utils/money_format.dart';
import '../utils/goal_reminder.dart';
import 'add_edit_goal_screen.dart';
import 'goal_contributions_screen.dart';

class GoalsScreen extends StatefulWidget {
  const GoalsScreen({
    super.key,
    this.goalService,
    this.goalsStream,
    this.initialDate,
    this.contributionsForGoal,
    this.contributionService,
    this.goalReminderEvaluator,
  });
  final GoalService? goalService;
  final Stream<List<FinancialGoal>>? goalsStream;
  final DateTime? initialDate;
  final Stream<List<GoalContribution>> Function(String goalId)?
  contributionsForGoal;
  final GoalContributionService? contributionService;
  final GoalReminderEvaluator? goalReminderEvaluator;
  @override
  State<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends State<GoalsScreen> with WidgetsBindingObserver {
  Stream<List<FinancialGoal>>? _goals;
  String? _connectionError;
  bool _deleting = false;
  late DateTime _currentDate;
  Timer? _dateChangeTimer;
  final Map<String, FinancialGoal> _latestGoals = {};

  @override
  void initState() {
    super.initState();
    _currentDate = widget.initialDate ?? DateTime.now();
    WidgetsBinding.instance.addObserver(this);
    _connect();
    _scheduleDateRefresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshDateAndReminders();
  }

  void _scheduleDateRefresh() {
    _dateChangeTimer?.cancel();
    if (widget.initialDate != null) return;
    final now = DateTime.now();
    final nextDay = DateTime(now.year, now.month, now.day + 1);
    final delay = nextDay.difference(now) + const Duration(milliseconds: 20);
    _dateChangeTimer = Timer(delay, _refreshDateAndReminders);
  }

  void _refreshDateAndReminders() {
    _dateChangeTimer?.cancel();
    if (mounted && widget.initialDate == null) {
      setState(() => _currentDate = DateTime.now());
    }
    _reevaluateKnownGoals();
    _scheduleDateRefresh();
  }

  void _reevaluateKnownGoals() {
    final evaluator = widget.goalReminderEvaluator;
    if (evaluator == null) return;
    for (final goal in _latestGoals.values) {
      unawaited(evaluator.evaluate(goal));
    }
  }

  void _evaluateGoal(FinancialGoal goal) {
    _latestGoals[goal.id] = goal;
    final evaluator = widget.goalReminderEvaluator;
    if (evaluator != null) unawaited(evaluator.evaluate(goal));
  }

  @override
  void dispose() {
    _dateChangeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _connect() {
    try {
      _connectionError = null;
      _goals =
          widget.goalsStream ??
          (widget.goalService ?? GoalService()).watchGoals();
    } catch (error, stack) {
      developer.log(
        'Unable to open goals stream',
        error: error,
        stackTrace: stack,
      );
      _connectionError = error is GoalServiceException
          ? error.message
          : 'Please sign in to view your goals.';
    }
  }

  Future<void> _openForm({FinancialGoal? goal}) async => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => AddEditGoalScreen(
        goalService: widget.goalService,
        existingGoal: goal,
      ),
    ),
  );
  Future<void> _delete(FinancialGoal goal) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete goal?'),
        content: Text(
          'Delete “${goal.name}” and permanently delete its contribution history? This cannot be undone.',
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
    if (confirm != true || !mounted || _deleting) return;
    setState(() => _deleting = true);
    try {
      await (widget.goalService ?? GoalService()).deleteGoal(goal.id);
      _latestGoals.remove(goal.id);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Goal deleted.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is GoalServiceException
                  ? error.message
                  : 'Unable to delete this goal.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: FinanceGradientAppBar(
      title: const Text('Goal Planner'),
      actions: [
        IconButton(
          tooltip: 'Add Goal',
          onPressed: () => _openForm(),
          icon: const Icon(Icons.add),
        ),
      ],
    ),
    body: _connectionError != null
        ? _error(_connectionError!)
        : StreamBuilder<List<FinancialGoal>>(
            stream: _goals,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _error(
                  snapshot.error is GoalServiceException
                      ? (snapshot.error as GoalServiceException).message
                      : 'Unable to load goals. Please try again.',
                );
              }
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Center(
                  child: CircularProgressIndicator(color: Color(0xFF00BFA5)),
                );
              }
              final goals = snapshot.data ?? const <FinancialGoal>[];
              if (goals.isEmpty) {
                _latestGoals.clear();
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.track_changes,
                          size: 52,
                          color: Color(0xFF00BFA5),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'No goals yet',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Create a goal to start tracking your progress.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: () => _openForm(),
                          icon: const Icon(Icons.add),
                          label: const Text('Add Goal'),
                        ),
                      ],
                    ),
                  ),
                );
              }
              final currentGoalIds = goals.map((goal) => goal.id).toSet();
              _latestGoals.removeWhere((id, _) => !currentGoalIds.contains(id));
              final now = _currentDate;
              final sorted = [...goals]
                ..sort((a, b) => a.targetDate.compareTo(b.targetDate));
              return ListView.separated(
                padding: const EdgeInsets.all(20),
                itemCount: sorted.length,
                separatorBuilder: (_, _) => const SizedBox(height: 14),
                itemBuilder: (context, index) {
                  final source = sorted[index];
                  final stream =
                      widget.contributionsForGoal?.call(source.id) ??
                      (widget.goalsStream != null
                          ? Stream<List<GoalContribution>>.value(const [])
                          : (widget.contributionService ??
                                    GoalContributionService())
                                .watchContributions(source.id));
                  return StreamBuilder<List<GoalContribution>>(
                    stream: stream,
                    builder: (context, contributionSnapshot) {
                      if (contributionSnapshot.hasError) {
                        return Card(
                          child: ListTile(
                            title: Text(source.name),
                            subtitle: Text(
                              contributionSnapshot.error is GoalServiceException
                                  ? (contributionSnapshot.error as GoalServiceException).message
                                  : 'Unable to load contributions. Please try again.',
                            ),
                          ),
                        );
                      }
                      if (!contributionSnapshot.hasData) {
                        return const Card(
                          child: Center(
                            child: Padding(
                              padding: EdgeInsets.all(20),
                              child: CircularProgressIndicator(),
                            ),
                          ),
                        );
                      }
                      final total = contributionSnapshot.data!.fold<double>(
                        0,
                        (sum, item) => sum + item.amount,
                      );
                      final goal = source.withContributionTotal(total);
                      _evaluateGoal(goal);
                      return _GoalCard(
                        goal: goal,
                        status: goal.statusAt(now),
                        reminder: GoalReminder.message(goal, now),
                        onEdit: () => _openForm(goal: source),
                        onDelete: () => _delete(source),
                        onHistory: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => GoalContributionsScreen(
                              goal: source,
                              service: widget.contributionService,
                              contributionsStream: widget.contributionsForGoal
                                  ?.call(source.id),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
  );
  Widget _error(String message) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => setState(_connect),
            child: const Text('Retry'),
          ),
        ],
      ),
    ),
  );
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({
    required this.goal,
    required this.status,
    required this.reminder,
    required this.onEdit,
    required this.onDelete,
    required this.onHistory,
  });
  final FinancialGoal goal;
  final GoalStatus status;
  final String? reminder;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onHistory;
  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      GoalStatus.active => 'Active',
      GoalStatus.completed => 'Completed',
      GoalStatus.overdue => 'Overdue',
    };
    final color = switch (status) {
      GoalStatus.active => const Color(0xFF00897B),
      GoalStatus.completed => Colors.green.shade700,
      GoalStatus.overdue => Colors.red.shade700,
    };
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        goal.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (goal.category != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            goal.category!,
                            style: const TextStyle(color: Colors.grey),
                          ),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Goal actions',
                  onSelected: (v) => v == 'edit' ? onEdit() : onDelete(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: Colors.red))),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ValueChip(label: label, color: color),
                _ValueChip(
                  label:
                      'Due ${DateFormat('dd MMM yyyy').format(goal.targetDate)}',
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (reminder != null) ...[
              Row(
                children: [
                  const Icon(
                    Icons.schedule,
                    size: 16,
                    color: Color(0xFF00897B),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    reminder!,
                    style: const TextStyle(
                      color: Color(0xFF00695C),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            _amountRow('Target', goal.targetAmount),
            _amountRow('Saved', goal.currentSaved),
            _amountRow('Remaining', goal.remainingAmount),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: goal.displayedProgress,
              minHeight: 8,
              borderRadius: BorderRadius.circular(8),
              backgroundColor: Colors.grey.shade200,
              color: const Color(0xFF00BFA5),
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: onHistory,
              icon: const Icon(Icons.history),
              label: const Text('Contribution History'),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${(goal.progress * 100).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}% saved',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _amountRow(String label, double amount) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Colors.black54)),
        Text(
          formatPkr(amount),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

class _ValueChip extends StatelessWidget {
  const _ValueChip({required this.label, this.color});
  final String label;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: (color ?? const Color(0xFF607D8B)).withValues(alpha: .1),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: color ?? const Color(0xFF607D8B),
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
