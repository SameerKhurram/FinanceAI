import 'package:flutter/material.dart';

import '../models/expense_category.dart';
import '../utils/budget_calculator.dart';
import '../utils/money_format.dart';

class BudgetCard extends StatelessWidget {
  const BudgetCard({
    super.key,
    required this.progress,
    required this.onEdit,
    required this.onDelete,
  });

  final BudgetProgress progress;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final category = ExpenseCategories.byName(progress.budget.category);
    final status = progress.status;
    final color = switch (status) {
      BudgetStatus.onTrack => const Color(0xFF00897B),
      BudgetStatus.nearLimit => const Color(0xFF9A6700),
      BudgetStatus.limitReached => const Color(0xFFC45500),
      BudgetStatus.exceeded => Theme.of(context).colorScheme.error,
    };
    final warning = switch (status) {
      BudgetStatus.onTrack => null,
      BudgetStatus.nearLimit =>
        'You have used ${progress.percentageUsed.toStringAsFixed(1)}% of your ${category.name} budget.',
      BudgetStatus.limitReached =>
        'You have reached your ${category.name} budget.',
      BudgetStatus.exceeded =>
        'You exceeded your ${category.name} budget by ${formatPkr(progress.exceededAmount)}.',
    };
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(category.icon, color: category.color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    category.name,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Manage ${category.name} budget',
                  enabled: onEdit != null || onDelete != null,
                  onSelected: (action) =>
                      action == 'edit' ? onEdit?.call() : onDelete?.call(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: Colors.red))),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Spent ${formatPkr(progress.spent)} / ${formatPkr(progress.budget.limit)}',
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: (progress.percentageUsed / 100).clamp(0.0, 1.0),
              color: color,
              backgroundColor: color.withValues(alpha: 0.12),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              semanticsLabel:
                  '${category.name} budget, ${progress.percentageUsed.toStringAsFixed(1)}% used',
            ),
            const SizedBox(height: 12),
            Text(
              '${progress.percentageUsed.toStringAsFixed(1)}% used · ${status.label}',
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              status == BudgetStatus.exceeded
                  ? 'Exceeded by ${formatPkr(progress.exceededAmount)}'
                  : 'Remaining ${formatPkr(progress.remaining.abs() < BudgetCalculator.moneyEpsilon ? 0 : progress.remaining)}',
            ),
            if (warning != null) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, color: color, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(warning, style: TextStyle(color: color)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
