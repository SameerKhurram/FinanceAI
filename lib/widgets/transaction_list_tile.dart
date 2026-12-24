import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/expense_category.dart';
import '../models/finance_transaction.dart';
import '../utils/money_format.dart';

class TransactionListTile extends StatelessWidget {
  const TransactionListTile({
    super.key,
    required this.transaction,
    this.onTap,
    this.onEdit,
    this.onDelete,
  });

  final FinanceTransaction transaction;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final category = transaction.isExpense
        ? ExpenseCategories.byName(transaction.category)
        : null;
    final isExpense = transaction.isExpense;
    final isIncome = transaction.isIncome;
    final amountText = formatPkr(transaction.amount);
    final dateText = DateFormat('dd MMM yyyy').format(transaction.date);

    return ListTile(
      onTap: onTap ?? onEdit,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      leading: CircleAvatar(
        backgroundColor:
            (category?.color ??
                    (isIncome ? const Color(0xFF00BFA5) : Colors.grey))
                .withValues(alpha: 0.15),
        child: Icon(
          category?.icon ??
              (isIncome
                  ? Icons.account_balance_wallet_outlined
                  : Icons.help_outline),
          color:
              category?.color ??
              (isIncome ? const Color(0xFF00BFA5) : Colors.grey),
          size: 20,
        ),
      ),
      title: Text(
        transaction.description,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${isExpense
            ? 'Expense'
            : isIncome
            ? 'Income'
            : 'Unknown type'} · ${transaction.category} · $dateText',
        style: const TextStyle(color: Colors.grey, fontSize: 12),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${isExpense
                ? '- '
                : isIncome
                ? '+ '
                : ''}$amountText',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: isExpense
                  ? Colors.redAccent
                  : isIncome
                  ? const Color(0xFF00BFA5)
                  : Colors.grey,
            ),
          ),
          if (onEdit != null || onDelete != null)
            PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'edit') {
                  onEdit?.call();
                } else if (value == 'delete') {
                  onDelete?.call();
                }
              },
              itemBuilder: (context) => [
                if (onEdit != null)
                  const PopupMenuItem(value: 'edit', child: Text('Edit')),
                if (onDelete != null)
                  const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: Colors.red))),
              ],
            ),
        ],
      ),
    );
  }
}
