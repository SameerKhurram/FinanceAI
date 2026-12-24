import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';

import '../models/finance_transaction.dart';
import '../services/csv_import_service.dart';
import '../services/transaction_service.dart';
import '../utils/money_format.dart';
import '../widgets/finance_form_controls.dart';

class CsvImportScreen extends StatefulWidget {
  const CsvImportScreen({
    super.key,
    CsvImportService? csvService,
    TransactionService? transactionService,
    Future<FilePickerResult?> Function()? pickFile,
  }) : _csvService = csvService,
       _transactionService = transactionService,
       _pickFile = pickFile;

  final CsvImportService? _csvService;
  final TransactionService? _transactionService;
  final Future<FilePickerResult?> Function()? _pickFile;

  @override
  State<CsvImportScreen> createState() => _CsvImportScreenState();
}

class _CsvImportScreenState extends State<CsvImportScreen> {
  late final CsvImportService _csvService =
      widget._csvService ?? CsvImportService();
  late final TransactionService _transactionService =
      widget._transactionService ?? TransactionService();

  bool _isReading = false;
  bool _isImporting = false;
  String? _fileName;
  String? _content;
  CsvParseResult? _result;
  String? _error;
  bool _isCategorizing = false;
  int _categorizationRun = 0;
  Future<void> _categorizationQueue = Future<void>.value();

  Future<void> _pickFile() async {
    setState(() {
      _isReading = true;
      _error = null;
    });

    try {
      final picked = widget._pickFile != null
          ? await widget._pickFile!()
          : await FilePicker.platform.pickFiles(
              type: FileType.any,
              withData: true,
            );

      if (picked == null || picked.files.isEmpty) {
        return;
      }

      final file = picked.files.first;
      final run = ++_categorizationRun;
      _csvService.resetCategorizationSession();
      setState(() {
        _fileName = file.name;
        _content = null;
        _result = null;
        _isCategorizing = false;
      });
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw const CsvImportException(
          'This file could not be read. Please try another CSV file.',
        );
      }

      final selectionError = CsvFileValidator.selectionError(
        fileName: file.name,
        bytes: bytes,
      );
      if (selectionError != null) {
        throw CsvImportException(selectionError);
      }

      final content = _decodeBytes(bytes);
      final parsed = _csvService.parse(content: content);
      setState(() {
        _content = content;
      });
      _startCategorization(parsed, run: run);
    } on CsvImportException catch (error) {
      setState(() {
        _error = error.message;
        _result = null;
        _isCategorizing = false;
      });
    } on Object {
      setState(() {
        _error = 'Unable to open this file. Please try a valid CSV file.';
        _result = null;
        _isCategorizing = false;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isReading = false;
        });
      }
    }
  }

  String _decodeBytes(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } on Object {
      return latin1.decode(bytes);
    }
  }

  void _updateMapping(CsvColumnMapping mapping) {
    final content = _content;
    if (content == null) {
      return;
    }

    try {
      final parsed = _csvService.parse(content: content, mapping: mapping);
      final run = ++_categorizationRun;
      setState(() {
        _error = parsed.mapping.isComplete
            ? null
            : 'Map Date, Description, and Amount (or Debit/Credit) to continue.';
      });
      _startCategorization(parsed, run: run);
    } on CsvImportException catch (error) {
      setState(() {
        _error = error.message;
      });
    }
  }

  void _startCategorization(CsvParseResult parsed, {required int run}) {
    final hasExpenseFallback = parsed.validRows.any(
      (row) => row.type == TransactionType.expense && row.needsCategoryReview,
    );
    setState(() {
      _result = parsed;
      _isCategorizing = parsed.mapping.isComplete && hasExpenseFallback;
    });
    if (!_isCategorizing) return;

    _categorizationQueue = _categorizationQueue.then((_) async {
      if (!_isCurrentRun(run)) return;
      CsvParseResult resolved;
      try {
        resolved = await _csvService.categorizeExpenses(
          parsed,
          shouldContinue: () => _isCurrentRun(run),
        );
      } on Object {
        resolved = parsed.copyWith(
          validRows: parsed.validRows
              .map(
                (row) =>
                    row.type == TransactionType.expense &&
                        row.needsCategoryReview
                    ? row.copyWith(
                        category: 'Other',
                        categorySource: CategorySource.pending,
                        needsCategoryReview: true,
                      )
                    : row,
              )
              .toList(growable: false),
        );
      }
      if (_isCurrentRun(run)) {
        setState(() {
          _result = resolved;
          _isCategorizing = false;
        });
      }
    });
  }

  bool _isCurrentRun(int run) => mounted && run == _categorizationRun;

  Future<void> _importSelected() async {
    final result = _result;
    if (result == null) {
      return;
    }
    if (!result.mapping.isComplete) {
      setState(() {
        _error =
            'Map Date, Description, and Amount (or Debit/Credit) before importing.';
      });
      return;
    }

    final selected = result.validRows.where((row) => row.selected).toList();
    if (selected.isEmpty) {
      setState(() {
        _error = 'Select at least one valid transaction to import.';
      });
      return;
    }
    if (_isCategorizing) return;

    setState(() {
      _isImporting = true;
      _error = null;
    });

    try {
      final importResult = await _transactionService.importTransactions(
        selected.map((row) => row.toTransaction()).toList(),
      );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported ${importResult.imported} transaction(s). '
            '${importResult.duplicates} duplicate(s) skipped.',
          ),
        ),
      );
      Navigator.pop(context, importResult.imported > 0);
    } on TransactionServiceException catch (error) {
      setState(() {
        _error = error.message;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isImporting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: FinanceGradientAppBar(
        title: const Text(
          'Import CSV Statement',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Import transactions from a CSV bank statement.',
            style: TextStyle(color: Colors.grey),
          ),
          const SizedBox(height: 16),
          FinancePrimaryButton(
            label: _isReading ? 'Reading file...' : 'Select CSV file',
            onPressed: _isReading ? null : _pickFile,
            isLoading: _isReading,
          ),
          if (_fileName != null) ...[
            const SizedBox(height: 12),
            Text('Selected: $_fileName'),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          if (result != null) ...[
            const SizedBox(height: 24),
            const Text(
              'Column mapping',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            _mappingDropdown(
              label: 'Date',
              value: result.mapping.dateIndex,
              onChanged: (index) {
                _updateMapping(result.mapping.copyWith(dateIndex: index));
              },
            ),
            _mappingDropdown(
              label: 'Description',
              value: result.mapping.descriptionIndex,
              onChanged: (index) {
                _updateMapping(
                  result.mapping.copyWith(descriptionIndex: index),
                );
              },
            ),
            _mappingDropdown(
              label: 'Amount',
              value: result.mapping.amountIndex,
              onChanged: (index) {
                _updateMapping(result.mapping.copyWith(amountIndex: index));
              },
            ),
            _mappingDropdown(
              label: 'Debit (optional)',
              value: result.mapping.debitIndex,
              onChanged: (index) {
                _updateMapping(result.mapping.copyWith(debitIndex: index));
              },
            ),
            _mappingDropdown(
              label: 'Credit (optional)',
              value: result.mapping.creditIndex,
              onChanged: (index) {
                _updateMapping(result.mapping.copyWith(creditIndex: index));
              },
            ),
            _mappingDropdown(
              label: 'Category (optional)',
              value: result.mapping.categoryIndex,
              onChanged: (index) {
                _updateMapping(result.mapping.copyWith(categoryIndex: index));
              },
            ),
            _mappingDropdown(
              label: 'Type (optional)',
              value: result.mapping.typeIndex,
              onChanged: (index) {
                _updateMapping(result.mapping.copyWith(typeIndex: index));
              },
            ),
            const SizedBox(height: 16),
            Text(
              'Valid rows: ${result.validRows.length} · Skipped rows: ${result.invalidRows.length}',
            ),
            const SizedBox(height: 8),
            ...result.validRows.asMap().entries.map((entry) {
              final index = entry.key;
              final row = entry.value;
              return CheckboxListTile(
                value: row.selected,
                onChanged: (value) {
                  setState(() {
                    final updated = List<CsvParsedRow>.from(result.validRows);
                    updated[index] = row.copyWith(selected: value ?? false);
                    _result = CsvParseResult(
                      headers: result.headers,
                      mapping: result.mapping,
                      validRows: updated,
                      invalidRows: result.invalidRows,
                    );
                  });
                },
                title: Text(row.description),
                subtitle: Text(
                  '${row.type == TransactionType.income ? 'Income' : 'Expense'} · ${formatPkr(row.amount)} · ${_rowCategoryLabel(row)} · ${row.date.toIso8601String().split('T').first}',
                ),
              );
            }),
            if (result.invalidRows.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text(
                'Skipped rows',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              ...result.invalidRows.map(
                (row) => ListTile(
                  dense: true,
                  title: Text('Row ${row.rowNumber}: ${row.reason}'),
                  subtitle: Text(row.rawValues.join(', ')),
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Text(
              'Review suggested expense categories before importing. Income categories are assigned automatically.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
            const SizedBox(height: 16),
            FinancePrimaryButton(
              label: _isCategorizing
                  ? 'Categorizing expenses...'
                  : 'Import selected',
              onPressed: _isImporting || _isCategorizing
                  ? null
                  : _importSelected,
              isLoading: _isImporting || _isCategorizing,
            ),
          ],
        ],
      ),
    );
  }

  String _rowCategoryLabel(CsvParsedRow row) {
    if (_isCategorizing &&
        row.type == TransactionType.expense &&
        row.needsCategoryReview) {
      return 'Categorizing...';
    }
    if (row.type == TransactionType.expense &&
        row.resolvedCategorySource == CategorySource.pending) {
      return '${row.category} · Review';
    }
    return row.category;
  }

  Widget _mappingDropdown({
    required String label,
    required int? value,
    required ValueChanged<int?> onChanged,
  }) {
    final headers = _result?.headers ?? const <String>[];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButtonFormField<int?>(
        initialValue: value,
        decoration: InputDecoration(labelText: label),
        items: [
          const DropdownMenuItem<int?>(value: null, child: Text('Not mapped')),
          ...headers.asMap().entries.map(
            (entry) => DropdownMenuItem<int?>(
              value: entry.key,
              child: Text('${entry.key + 1}. ${entry.value}'),
            ),
          ),
        ],
        onChanged: onChanged,
      ),
    );
  }
}
