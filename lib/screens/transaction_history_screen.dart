import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';

import '../models/finance_transaction.dart';
import '../services/transaction_service.dart';
import '../widgets/transaction_list_tile.dart';
import 'add_expense_screen.dart';

enum TransactionHistoryFilter { all, expenses, income }

class TransactionHistoryScreen extends StatefulWidget {
  const TransactionHistoryScreen({
    super.key,
    this.transactionsStream,
    this.transactionService,
  });

  final Stream<List<FinanceTransaction>>? transactionsStream;
  final TransactionService? transactionService;

  @override
  State<TransactionHistoryScreen> createState() =>
      _TransactionHistoryScreenState();
}

class _TransactionHistoryScreenState extends State<TransactionHistoryScreen> {
  late final TransactionService _transactionService =
      widget.transactionService ?? TransactionService();
  late final Stream<List<FinanceTransaction>> _transactions =
      widget.transactionsStream ?? _transactionService.watchTransactions();
  TransactionHistoryFilter _filter = TransactionHistoryFilter.all;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: FinanceGradientAppBar(
        title: const Text(
          'Transaction History',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<TransactionHistoryFilter>(
              segments: const [
                ButtonSegment(
                  value: TransactionHistoryFilter.all,
                  label: Text('All'),
                ),
                ButtonSegment(
                  value: TransactionHistoryFilter.expenses,
                  label: Text('Expenses'),
                ),
                ButtonSegment(
                  value: TransactionHistoryFilter.income,
                  label: Text('Income'),
                ),
              ],
              selected: {_filter},
              onSelectionChanged: (selection) =>
                  setState(() => _filter = selection.first),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<FinanceTransaction>>(
              stream: _transactions,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(color: Color(0xFF00BFA5)),
                  );
                }

                if (snapshot.hasError) {
                  final message = snapshot.error is TransactionServiceException
                      ? (snapshot.error as TransactionServiceException).message
                      : 'Unable to load transactions. Please try again.';
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(message, textAlign: TextAlign.center),
                    ),
                  );
                }

                final transactions =
                    (snapshot.data ?? const <FinanceTransaction>[])
                        .where(
                          (transaction) => switch (_filter) {
                            TransactionHistoryFilter.all =>
                              transaction.isExpense || transaction.isIncome,
                            TransactionHistoryFilter.expenses =>
                              transaction.isExpense,
                            TransactionHistoryFilter.income =>
                              transaction.isIncome,
                          },
                        )
                        .toList(growable: false);
                if (transactions.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _filter == TransactionHistoryFilter.all
                            ? 'No transactions yet.'
                            : _filter == TransactionHistoryFilter.expenses
                            ? 'No expenses yet.'
                            : 'No income yet.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  itemCount: transactions.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final transaction = transactions[index];
                    return TransactionListTile(
                      transaction: transaction,
                      onEdit: () => _edit(context, transaction),
                      onDelete: () =>
                          _delete(context, _transactionService, transaction),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    FinanceTransaction transaction,
  ) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) =>
            AddExpenseScreen(existingTransaction: transaction),
      ),
    );
  }

  Future<void> _delete(
    BuildContext context,
    TransactionService service,
    FinanceTransaction transaction,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text('Delete transaction?'),
          content: const Text(
            'Are you sure you want to delete this transaction?',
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
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    try {
      await service.deleteTransaction(transaction.id);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Transaction deleted.')));
      }
    } on TransactionServiceException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }
}
