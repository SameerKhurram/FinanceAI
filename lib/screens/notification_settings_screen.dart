import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';

import '../models/notification_preferences.dart';
import '../services/notification_service.dart';

class NotificationSettingsScreen extends StatelessWidget {
  const NotificationSettingsScreen({
    super.key,
    this.notificationService,
    this.firebaseAuth,
  });

  final NotificationService? notificationService;
  final FirebaseAuth? firebaseAuth;

  FirebaseAuth get _auth => firebaseAuth ?? FirebaseAuth.instance;
  NotificationService get _notifications =>
      notificationService ?? NotificationService(firebaseAuth: _auth);

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF7F9FC),
    appBar: FinanceGradientAppBar(
      title: const Text(
        'Notification settings',
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
      ),
    ),
    body: StreamBuilder<User?>(
      stream: _auth.authStateChanges(),
      initialData: _auth.currentUser,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('Unable to check your sign-in status.'),
          );
        }
        final user = snapshot.data;
        if (user == null) {
          return const Center(
            child: Text('Please sign in to manage notification settings.'),
          );
        }
        return _PreferencesPanel(
          key: ValueKey(user.uid),
          uid: user.uid,
          auth: _auth,
          notifications: _notifications,
        );
      },
    ),
  );
}

class _PreferencesPanel extends StatefulWidget {
  const _PreferencesPanel({
    super.key,
    required this.uid,
    required this.auth,
    required this.notifications,
  });

  final String uid;
  final FirebaseAuth auth;
  final NotificationService notifications;

  @override
  State<_PreferencesPanel> createState() => _PreferencesPanelState();
}

class _PreferencesPanelState extends State<_PreferencesPanel> {
  late Future<NotificationPreferences> _loadFuture;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadFuture = _load();
  }

  Future<NotificationPreferences> _load() async {
    if (widget.auth.currentUser?.uid != widget.uid) {
      throw const NotificationServiceException('Your sign-in session changed.');
    }
    final preferences = await widget.notifications.getPreferences();
    if (widget.auth.currentUser?.uid != widget.uid) {
      throw const NotificationServiceException('Your sign-in session changed.');
    }
    return preferences;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<NotificationPreferences>(
    future: _loadFuture,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting &&
          !snapshot.hasData) {
        return const Center(
          child: CircularProgressIndicator(color: Color(0xFF00BFA5)),
        );
      }
      if (snapshot.hasError || snapshot.data == null) {
        final error = snapshot.error;
        final message = error is NotificationServiceException
            ? error.message
            : 'Unable to load notification settings right now.';
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message, textAlign: TextAlign.center),
                TextButton.icon(
                  onPressed: () => setState(() => _loadFuture = _load()),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        );
      }

      final preferences = snapshot.data!;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 4, 4, 14),
            child: Text(
              'Choose which alerts FinanceAI can create for you.',
              style: TextStyle(color: Color(0xFF64748B)),
            ),
          ),
          _settingCard(
            title: 'Expense notifications',
            subtitle: 'When an expense is recorded or imported.',
            value: preferences.expenseNotifications,
            onChanged: (value) =>
                _save(preferences.copyWith(expenseNotifications: value)),
          ),
          _settingCard(
            title: 'Budget notifications',
            subtitle: 'When category spending reaches budget thresholds.',
            value: preferences.budgetNotifications,
            onChanged: (value) =>
                _save(preferences.copyWith(budgetNotifications: value)),
          ),
          _settingCard(
            title: 'Savings goal reminders',
            subtitle: 'As an active goal deadline approaches.',
            value: preferences.goalReminders,
            onChanged: (value) =>
                _save(preferences.copyWith(goalReminders: value)),
          ),
          _settingCard(
            title: 'Unusual-spending alerts',
            subtitle:
                'For unusually high expenses compared with recent spending.',
            value: preferences.unusualSpendingAlerts,
            onChanged: (value) =>
                _save(preferences.copyWith(unusualSpendingAlerts: value)),
          ),
          if (_saving)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: Text('Saving settings…')),
            ),
        ],
      );
    },
  );

  Widget _settingCard({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => Card(
    color: Colors.white,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: Color(0xFFE2E8F0)),
    ),
    child: SwitchListTile.adaptive(
      value: value,
      onChanged: _saving ? null : onChanged,
      activeTrackColor: const Color(0xFF00BFA5),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: Color(0xFF64748B)),
      ),
    ),
  );

  Future<void> _save(NotificationPreferences updated) async {
    if (_saving || widget.auth.currentUser?.uid != widget.uid) return;
    setState(() => _saving = true);
    Object? saveError;
    try {
      await widget.notifications.updatePreferences(updated);
    } on Object catch (error) {
      saveError = error;
    }

    if (!mounted || widget.auth.currentUser?.uid != widget.uid) return;
    setState(() {
      _saving = false;
      if (saveError == null) _loadFuture = Future.value(updated);
    });

    final message = saveError == null
        ? 'Notification settings saved.'
        : saveError is NotificationServiceException
        ? saveError.message
        : 'Could not save notification settings. Please try again.';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
