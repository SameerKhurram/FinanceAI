import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';

import '../services/finance_backup_service.dart';

class BackupRestoreScreen extends StatefulWidget {
  const BackupRestoreScreen({super.key, FinanceBackupService? service})
    : _service = service;

  final FinanceBackupService? _service;

  @override
  State<BackupRestoreScreen> createState() => _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends State<BackupRestoreScreen> {
  late final FinanceBackupService _service =
      widget._service ?? FinanceBackupService();
  bool _busy = false;

  Future<void> _createBackup() async {
    final password = await _passwordDialog(confirmation: true);
    if (password == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final bytes = await _service.createBackupFile(password);
      final date = DateTime.now();
      final filename =
          'financeai-backup-${date.year.toString().padLeft(4, '0')}'
          '${date.month.toString().padLeft(2, '0')}'
          '${date.day.toString().padLeft(2, '0')}.json';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save encrypted FinanceAI backup',
        fileName: filename,
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
      );
      if (!mounted) return;
      _message(
        path == null
            ? 'Backup was created but not saved.'
            : 'Encrypted backup saved. Keep the file and password somewhere safe.',
      );
    } on FinanceBackupException catch (error) {
      if (mounted) _message(error.message);
    } on Object {
      if (mounted) _message('Could not save the backup. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    final selection = await FilePicker.platform.pickFiles(
      dialogTitle: 'Choose encrypted FinanceAI backup',
      type: FileType.custom,
      allowedExtensions: const ['json'],
      withData: true,
    );
    if (selection == null || selection.files.isEmpty || !mounted) return;
    final Uint8List? bytes = selection.files.single.bytes;
    if (bytes == null) {
      _message('Could not read that file. Choose the backup again.');
      return;
    }
    final password = await _passwordDialog(confirmation: false);
    if (password == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final backup = await _service.validateBackupFile(bytes, password);
      if (!mounted) return;
      final confirmed = await _confirmRestore(backup.counts);
      if (confirmed != true || !mounted) return;
      final result = await _service.restoreBackup(backup);
      if (mounted) _showResult(result);
    } on FinanceBackupException catch (error) {
      if (mounted) _message(error.message);
    } on Object {
      if (mounted) {
        _message('Restore could not be completed. Retry is safe.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _passwordDialog({required bool confirmation}) =>
      showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _BackupPasswordDialog(confirmation: confirmation),
      );

  Future<bool?> _confirmRestore(BackupRecordCounts counts) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Restore missing records?'),
      content: Text(
        'This backup contains ${counts.total} records: '
        '${counts.profiles} profile, ${counts.transactions} transactions, '
        '${counts.budgets} budgets, ${counts.goals} goals, '
        '${counts.contributions} contributions, and '
        '${counts.notificationPreferences} preference record(s).\n\n'
        'Up to ${counts.potentiallyRestorable} records can be restored. '
        '${counts.ruleBlocked} legacy record(s) do not meet current creation '
        'rules and will be skipped. Existing records will never be overwritten.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Restore missing'),
        ),
      ],
    ),
  );

  void _showResult(BackupRestoreResult result) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore result'),
        content: Text(
          'Restored: ${result.restored}\n'
          'Already present and skipped: ${result.skipped}\n'
          'Skipped because some older records no longer meet current requirements. ${result.ruleBlocked}\n'
          'Failed: ${result.failed}\n'
          'Not attempted: ${result.remaining}'
          '${result.failed > 0 || result.remaining > 0 ? '\n\nYou can retry safely; existing records will be skipped.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF7F9FC),
    appBar: FinanceGradientAppBar(
      centerTitle: true,
      title: const Text(
        'Backup & Recovery',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline_rounded, color: Color(0xFF00A896)),
              SizedBox(height: 12),
              Text(
                'Your data stays yours',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 8),
              Text(
                'Create a password-protected file containing your profile, '
                'transactions, budgets, savings goals, contributions, and '
                'notification preferences. Notifications and sign-in credentials '
                'are not included. Restore requires the same FinanceAI account. '
                'It adds missing records and never overwrites existing records.',
                style: TextStyle(color: Color(0xFF64748B), height: 1.45),
              ),
              SizedBox(height: 8),
              Text(
                'Keep both the backup file and its password safe. FinanceAI '
                'cannot recover a forgotten backup password.',
                style: TextStyle(
                  color: Color(0xFF475569),
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _busy ? null : _createBackup,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.download_rounded),
          label: const Text('Create encrypted backup'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF00A896),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _busy ? null : _restoreBackup,
          icon: const Icon(Icons.restore_rounded),
          label: const Text('Restore from backup'),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF008F80),
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
        ),
      ],
    ),
  );
}

class _BackupPasswordDialog extends StatefulWidget {
  const _BackupPasswordDialog({required this.confirmation});
  final bool confirmation;

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  void _submit() {
    final password = _password.text;
    if (password.length < 12 || password.length > 256) {
      setState(() => _error = 'Use 12 to 256 characters.');
      return;
    }
    if (widget.confirmation && password != _confirmation.text) {
      setState(() => _error = 'The passwords do not match.');
      return;
    }
    Navigator.pop(context, password);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.confirmation ? 'Protect your backup' : 'Unlock backup'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _password,
          autofocus: true,
          obscureText: _obscure,
          decoration: InputDecoration(
            labelText: 'Backup password',
            helperText: 'Use at least 12 characters.',
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
            ),
          ),
          onSubmitted: (_) => widget.confirmation
              ? FocusScope.of(context).nextFocus()
              : _submit(),
        ),
        if (widget.confirmation)
          TextField(
            controller: _confirmation,
            obscureText: _obscure,
            decoration: const InputDecoration(labelText: 'Confirm password'),
            onSubmitted: (_) => _submit(),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Continue')),
    ],
  );
}
