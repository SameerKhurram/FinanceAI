import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';

import '../models/finance_transaction.dart';
import '../services/transaction_service.dart';
import '../widgets/transaction_list_tile.dart';
import 'add_expense_screen.dart';
import 'csv_import_screen.dart';
import 'sms_import_screen.dart';
import 'transaction_history_screen.dart';

class TransactionHubScreen extends StatefulWidget {
  const TransactionHubScreen({
    super.key,
    this.active = true,
    this.transactionsStream,
    this.transactionService,
  });

  // The navigation stack keeps tabs mounted. Subscribe only while Records is
  // selected, so the hidden tab does not maintain an extra Firestore listener.
  final bool active;
  final Stream<List<FinanceTransaction>>? transactionsStream;
  final TransactionService? transactionService;

  @override
  State<TransactionHubScreen> createState() => _TransactionHubScreenState();
}

class _TransactionHubScreenState extends State<TransactionHubScreen> {
  static const _teal = FinanceTheme.primary;
  static const _blue = FinanceTheme.secondary;
  late final TransactionService _service =
      widget.transactionService ?? TransactionService();
  Stream<List<FinanceTransaction>>? _stream;
  AsyncSnapshot<List<FinanceTransaction>>? _latest;
  bool _connectionFailed = false;

  @override
  void didUpdateWidget(covariant TransactionHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _stream = null;
      _latest = null;
      _connectionFailed = false;
    }
  }

  Stream<List<FinanceTransaction>>? _connect() {
    if (_stream != null || _connectionFailed) return _stream;
    try {
      final source = widget.transactionsStream ?? _service.watchTransactions();
      _stream = source.asBroadcastStream(
        onCancel: (subscription) {
          subscription.cancel();
        },
      );
    } on Object {
      _connectionFailed = true;
    }
    return _stream;
  }

  // Replay the current snapshot to history, then share the live subscription.
  Stream<List<FinanceTransaction>> _historyStream() {
    final stream = _stream;
    final latest = _latest;
    if (stream == null) {
      return Stream.error(
        const TransactionServiceException(
          'Unable to load transactions. Please try again.',
        ),
      );
    }
    return Stream.multi((controller) {
      if (latest?.hasData ?? false) controller.add(latest!.data!);
      if (latest?.hasError ?? false) {
        controller.addError(latest!.error!, latest.stackTrace);
      }
      final subscription = stream.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      controller.onCancel = subscription.cancel;
    });
  }

  void _open(Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  void _openHistory() {
    _open(
      TransactionHistoryScreen(
        transactionsStream: _historyStream(),
        transactionService:
            widget.transactionService ??
            (widget.transactionsStream == null ? _service : null),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    final stream = _connect();
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: FinanceGradientAppBar(
        title: const Text('Records'),
      ),
      body: StreamBuilder<List<FinanceTransaction>>(
        stream: stream,
        builder: (context, snapshot) {
          _latest = snapshot;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Manage your transactions in one place.',
                style: TextStyle(fontSize: 16, color: Colors.black54),
              ),
              const SizedBox(height: 20),
              _HubAction(
                title: 'Scan SMS',
                subtitle: 'Find transactions from your messages.',
                icon: Icons.sms_outlined,
                color: _teal,
                onTap: () => _open(const SmsImportScreen()),
              ),
              const SizedBox(height: 12),
              _HubAction(
                title: 'Import CSV',
                subtitle: 'Import transactions from a bank statement.',
                icon: Icons.upload_file_outlined,
                color: _blue,
                onTap: () => _open(const CsvImportScreen()),
              ),
              const SizedBox(height: 8),
              _HubAction(
                title: 'Add manually',
                subtitle: 'For cash and missing transactions.',
                icon: Icons.add_circle_outline,
                color: Colors.blueGrey,
                secondary: true,
                onTap: () => _open(const AddExpenseScreen()),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Recent Transactions',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _openHistory,
                    child: const Text('View History'),
                  ),
                ],
              ),
              if (stream == null)
                const _HubMessage(
                  'Unable to load transactions. Please try again.',
                )
              else
                _preview(snapshot),
            ],
          );
        },
      ),
    );
  }

  Widget _preview(AsyncSnapshot<List<FinanceTransaction>> snapshot) {
    if (snapshot.hasError) {
      return const _HubMessage(
        'Unable to load transactions. Please try again.',
      );
    }
    if (!snapshot.hasData) {
      return const Center(child: CircularProgressIndicator());
    }
    final transactions = snapshot.data!.take(5).toList();
    if (transactions.isEmpty) return const _HubMessage('No transactions yet.');
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          for (final transaction in transactions)
            TransactionListTile(transaction: transaction, onTap: _openHistory),
        ],
      ),
    );
  }
}

class _HubMessage extends StatelessWidget {
  const _HubMessage(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Text(message, style: const TextStyle(color: Colors.black54)),
  );
}

class _HubAction extends StatelessWidget {
  const _HubAction({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
    this.secondary = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final bool secondary;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: color.withValues(alpha: secondary ? 0.15 : 0.45)),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.all(secondary ? 12 : 18),
        child: Row(
          children: [
            CircleAvatar(
              radius: secondary ? 19 : 24,
              backgroundColor: color.withValues(alpha: 0.14),
              child: Icon(icon, color: Color.alphaBlend(FinanceTheme.scrim, color)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: secondary ? 15 : 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(subtitle, style: const TextStyle(color: Colors.black54)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: Colors.black45),
          ],
        ),
      ),
    ),
  );
}
