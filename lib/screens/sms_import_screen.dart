import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/finance_transaction.dart';
import '../services/sms_expense_categorization_service.dart';
import '../services/sms/sms_transaction_parser.dart';
import '../services/sms_inbox_service.dart';
import '../services/transaction_service.dart';
import '../utils/money_format.dart';
import '../widgets/finance_form_controls.dart';

class SmsImportScreen extends StatefulWidget {
  const SmsImportScreen({
    super.key,
    SmsInboxService? smsService,
    SmsExpenseCategorizationService? categorizationService,
    Future<Set<String>> Function(Iterable<String>)? findExistingFingerprints,
    Future<Set<String>> Function(List<FinanceTransaction>)?
    findExistingImportDuplicates,
    Future<TransactionImportResult> Function(List<FinanceTransaction>)?
    importTransactions,
  }) : _smsService = smsService,
       _categorizationService = categorizationService,
       _findExistingFingerprints = findExistingFingerprints,
       _findExistingImportDuplicates = findExistingImportDuplicates,
       _importTransactions = importTransactions;

  final SmsInboxService? _smsService;
  final SmsExpenseCategorizationService? _categorizationService;
  final Future<Set<String>> Function(Iterable<String>)?
  _findExistingFingerprints;
  final Future<Set<String>> Function(List<FinanceTransaction>)?
  _findExistingImportDuplicates;
  final Future<TransactionImportResult> Function(List<FinanceTransaction>)?
  _importTransactions;

  @override
  State<SmsImportScreen> createState() => _SmsImportScreenState();
}

class _SmsImportScreenState extends State<SmsImportScreen> {
  late final _transactionService = TransactionService();
  late final SmsExpenseCategorizationService _expenseCategorizer =
      widget._categorizationService ?? SmsExpenseCategorizationService();

  SmsInboxService get _smsService => widget._smsService ?? _defaultSmsService;
  late final SmsInboxService _defaultSmsService = SmsInboxService();

  Future<Set<String>> _findExistingFingerprints(Iterable<String> values) =>
      widget._findExistingFingerprints?.call(values) ??
      _transactionService.findExistingFingerprints(values);

  Future<TransactionImportResult> _importTransactions(
    List<FinanceTransaction> transactions,
  ) =>
      widget._importTransactions?.call(transactions) ??
      _transactionService.importTransactions(transactions);

  bool _isLoading = false;
  bool _isSaving = false;
  String? _error;
  List<ParsedSmsTransaction> _messages = [];
  Set<String> _alreadyImportedFingerprints = {};
  final Set<int> _selectedIndexes = {};
  final Map<int, FinanceTransaction> _resolvedTransactions = {};
  bool _isCategorizing = false;
  int _scanGeneration = 0;
  int _categorizationGeneration = 0;
  Future<void> _categorizationQueue = Future<void>.value();

  Future<void> _scan() async {
    final scan = ++_scanGeneration;
    ++_categorizationGeneration;
    _expenseCategorizer.resetSession();
    setState(() {
      _isLoading = true;
      _isCategorizing = false;
      _error = null;
      _messages = [];
      _alreadyImportedFingerprints = {};
      _selectedIndexes.clear();
      _resolvedTransactions.clear();
    });

    try {
      if (!_smsService.isPlatformSupported) {
        setState(() {
          _error =
              'SMS scanning is available on Android with permission.';
        });
        return;
      }

      final status = await _smsService.requestPermission();
      if (!_isCurrentScan(scan)) return;
      if (status.isPermanentlyDenied) {
        setState(() {
          _error =
              'SMS permission was denied. Enable it in system settings to scan bank messages.';
        });
        await openAppSettings();
        return;
      }
      if (!status.isGranted) {
        setState(() {
          _error =
              'SMS scanning is available on Android with permission.';
        });
        return;
      }

      final messages = await _smsService.readFinancialMessages();
      if (!_isCurrentScan(scan)) return;
      final parsedTransactions = messages
          .where((message) => message.isValid)
          .map((message) => message.toTransaction())
          .toList(growable: false);
      final existingFingerprints = widget._findExistingImportDuplicates != null
          ? await widget._findExistingImportDuplicates!(parsedTransactions)
          : widget._findExistingFingerprints != null
          ? await _findExistingFingerprints(
              parsedTransactions
                  .map((transaction) => transaction.importFingerprint)
                  .whereType<String>(),
            )
          : await _transactionService.findExistingImportDuplicates(
              parsedTransactions,
            );
      if (!_isCurrentScan(scan)) return;
      setState(() {
        _messages = messages;
        _alreadyImportedFingerprints = existingFingerprints;
        _selectedIndexes
          ..clear()
          ..addAll(
            messages
                .asMap()
                .entries
                .where(
                  (entry) =>
                      entry.value.isValid &&
                      !_alreadyImportedFingerprints.contains(
                        entry.value.toTransaction().importFingerprint,
                      ),
                )
                .map((entry) => entry.key),
          );
        _resolvedTransactions
          ..clear()
          ..addEntries(
            messages
                .asMap()
                .entries
                .where((entry) => entry.value.isValid)
                .map(
                  (entry) => MapEntry(entry.key, entry.value.toTransaction()),
                ),
          );
      });
      _scheduleExpenseCategorization();
    } on TransactionServiceException catch (error) {
      if (_isCurrentScan(scan)) setState(() => _error = error.message);
    } on SmsInboxException catch (error) {
      if (_isCurrentScan(scan)) setState(() => _error = error.message);
    } on Object {
      if (_isCurrentScan(scan)) {
        setState(() => _error = 'Unable to read SMS messages on this device.');
      }
    } finally {
      if (_isCurrentScan(scan)) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  bool _isCurrentScan(int scan) => mounted && scan == _scanGeneration;

  bool _isCurrentCategorization(int generation) =>
      mounted && generation == _categorizationGeneration;

  void _scheduleExpenseCategorization() {
    final generation = ++_categorizationGeneration;
    final indexes = _selectedIndexes
        .where(
          (index) =>
              index >= 0 &&
              index < _messages.length &&
              _messages[index].isValid &&
              !_alreadyImportedFingerprints.contains(
                _messages[index].toTransaction().importFingerprint,
              ) &&
              _messages[index].type == TransactionType.expense,
        )
        .toList(growable: false);
    if (indexes.isEmpty) {
      setState(() => _isCategorizing = false);
      return;
    }

    final transactions = indexes
        .map((index) => _messages[index].toTransaction())
        .toList(growable: false);
    setState(() => _isCategorizing = true);
    _categorizationQueue = _categorizationQueue.then((_) async {
      if (!_isCurrentCategorization(generation)) return;
      List<FinanceTransaction> resolved;
      try {
        resolved = await _expenseCategorizer.categorizeExpenses(
          transactions,
          shouldContinue: () => _isCurrentCategorization(generation),
        );
      } on Object {
        resolved = transactions
            .map(
              (transaction) => transaction.copyWith(
                category: 'Other',
                categorySource: CategorySource.pending,
              ),
            )
            .toList(growable: false);
      }
      if (!_isCurrentCategorization(generation)) return;
      setState(() {
        for (var i = 0; i < indexes.length; i++) {
          _resolvedTransactions[indexes[i]] = resolved[i];
        }
        _isCategorizing = false;
      });
    });
  }

  void _setMessageSelected(int index, bool selected) {
    setState(() {
      if (selected) {
        _selectedIndexes.add(index);
      } else {
        _selectedIndexes.remove(index);
      }
    });
    _scheduleExpenseCategorization();
  }

  FinanceTransaction _transactionFor(int index, ParsedSmsTransaction parsed) =>
      _resolvedTransactions[index] ?? parsed.toTransaction();

  String _categoryLabel(int index, ParsedSmsTransaction parsed) {
    final transaction = _transactionFor(index, parsed);
    if (transaction.type == TransactionType.expense &&
        transaction.categorySource == CategorySource.pending) {
      return '${transaction.category} · Review';
    }
    return transaction.category;
  }

  @override
  void dispose() {
    ++_scanGeneration;
    ++_categorizationGeneration;
    super.dispose();
  }

  Future<void> _importSelected() async {
    final selected = _selectedIndexes
        .map((index) => MapEntry(index, _messages[index]))
        .where(
          (entry) =>
              entry.value.isValid &&
              !_alreadyImportedFingerprints.contains(
                entry.value.toTransaction().importFingerprint,
              ),
        )
        .toList();

    if (selected.isEmpty) {
      setState(() {
        _error = 'Select at least one valid SMS transaction to save.';
      });
      return;
    }
    if (_isCategorizing) return;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final result = await _importTransactions(
        selected
            .map((entry) => _transactionFor(entry.key, entry.value))
            .toList(),
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Transactions saved: ${result.imported}. '
            '${result.duplicates} duplicate(s) skipped.',
          ),
        ),
      );
      Navigator.pop(context, result.imported > 0);
    } on TransactionServiceException catch (error) {
      setState(() {
        _error = error.message;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: FinanceGradientAppBar(
        title: const Text(
          'SMS Transactions',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Find transactions from your SMS messages. Review matches before saving.',
            style: TextStyle(color: Colors.grey),
          ),
          const SizedBox(height: 16),
          FinancePrimaryButton(
            label: 'Scan SMS messages',
            onPressed: _scan,
            isLoading: _isLoading,
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          if (_messages.isEmpty && !_isLoading && _error == null) ...[
            const SizedBox(height: 24),
            const Text(
              'Tap Scan SMS messages to find transactions.',
            ),
          ],
          ..._messages.asMap().entries.map((entry) {
            final index = entry.key;
            final parsed = entry.value;
            final isAlreadyImported =
                parsed.isValid &&
                _alreadyImportedFingerprints.contains(
                  parsed.toTransaction().importFingerprint,
                );
            final enabled = parsed.isValid && !isAlreadyImported;
            return CheckboxListTile(
              value: _selectedIndexes.contains(index),
              onChanged: enabled
                  ? (value) => _setMessageSelected(index, value ?? false)
                  : null,
              title: Text(parsed.description ?? 'Unreadable SMS'),
              subtitle: Text(
                isAlreadyImported
                    ? 'Already imported'
                    : enabled
                    ? '${parsed.type == TransactionType.income ? '+' : '-'} ${formatPkr(parsed.amount ?? 0)} · ${parsed.type} · ${_categoryLabel(index, parsed)}'
                    : parsed.validationError ?? 'Could not extract details.',
                style: isAlreadyImported
                    ? TextStyle(color: Theme.of(context).colorScheme.primary)
                    : !enabled
                    ? TextStyle(color: Theme.of(context).colorScheme.error)
                    : null,
              ),
            );
          }),
          if (_messages.isNotEmpty) ...[
            if (_isCategorizing) ...[
              const SizedBox(height: 12),
              const Text('Categorizing expenses...'),
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            if (_messages.every(
                  (message) =>
                      !message.isValid ||
                      _alreadyImportedFingerprints.contains(
                        message.toTransaction().importFingerprint,
                      ),
                ) &&
                _messages.any((message) => message.isValid)) ...[
              const SizedBox(height: 12),
              const Text(
                'All valid SMS transactions have already been imported.',
              ),
            ],
            const SizedBox(height: 16),
            FinancePrimaryButton(
              label: _isCategorizing
                  ? 'Categorizing expenses...'
                  : 'Save selected',
              onPressed: _isSaving || _isCategorizing ? null : _importSelected,
              isLoading: _isSaving || _isCategorizing,
            ),
          ],
        ],
      ),
    );
  }
}
