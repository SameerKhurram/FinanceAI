import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../theme/finance_theme.dart';
import 'package:intl/intl.dart';

import '../models/app_notification.dart';
import '../services/notification_service.dart';
import 'notification_settings_screen.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, this.notificationService, this.firebaseAuth});

  final NotificationService? notificationService;
  final FirebaseAuth? firebaseAuth;

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  int _retryGeneration = 0;
  final Set<String> _markingRead = {};

  FirebaseAuth get _auth => widget.firebaseAuth ?? FirebaseAuth.instance;
  NotificationService get _notifications =>
      widget.notificationService ?? NotificationService(firebaseAuth: _auth);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9FC),
      appBar: FinanceGradientAppBar(
        title: const Text(
          'Alerts',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          IconButton(
            key: const ValueKey('notification-settings-button'),
            tooltip: 'Notification settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => NotificationSettingsScreen(
                  notificationService: _notifications,
                  firebaseAuth: _auth,
                ),
              ),
            ),
          ),
        ],
      ),
      body: StreamBuilder<User?>(
        stream: _auth.authStateChanges(),
        initialData: _auth.currentUser,
        builder: (context, authSnapshot) {
          if (authSnapshot.hasError) {
            return _messageState(
              'Unable to check your sign-in status. Please try again.',
              action: _retryAuth,
            );
          }
          final user = authSnapshot.data;
          if (user == null) {
            return const Center(
              child: Text('Please sign in to view your alerts.'),
            );
          }
          return StreamBuilder<List<AppNotification>>(
            key: ValueKey('${user.uid}-$_retryGeneration'),
            stream: _notifications.watchNotifications(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                final error = snapshot.error;
                final message = error is NotificationServiceException
                    ? error.message
                    : 'Unable to load your alerts right now.';
                return _messageState(message, action: _retryNotifications);
              }
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Center(
                  child: CircularProgressIndicator(color: Color(0xFF00BFA5)),
                );
              }
              final notifications = snapshot.data ?? const <AppNotification>[];
              if (notifications.isEmpty) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.notifications_none,
                          size: 52,
                          color: Color(0xFF94A3B8),
                        ),
                        SizedBox(height: 12),
                        Text(
                          'No alerts yet',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 17,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Your expense, budget, and goal alerts will appear here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return ListView.separated(
                key: const ValueKey('notification-list'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: notifications.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) =>
                    _notificationTile(context, notifications[index]),
              );
            },
          );
        },
      ),
    );
  }

  Widget _notificationTile(BuildContext context, AppNotification notification) {
    final unread = notification.readAt == null;
    final pending = _markingRead.contains(notification.id);
    return Material(
      color: unread ? const Color(0xFFEAF8F6) : Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: ValueKey('notification-${notification.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: unread && !pending ? () => _markAsRead(notification) : null,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: unread ? const Color(0xFFB8E8E1) : const Color(0xFFE2E8F0),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  _categoryIcon(notification.category),
                  color: const Color(0xFF00A995),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            notification.title,
                            style: TextStyle(
                              fontWeight: unread
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: const Color(0xFF1E293B),
                            ),
                          ),
                        ),
                        if (pending)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else if (unread)
                          const CircleAvatar(
                            radius: 4,
                            backgroundColor: Color(0xFF00BFA5),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      notification.body,
                      style: const TextStyle(
                        color: Color(0xFF475569),
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 9),
                    Text(
                      DateFormat(
                        'MMM d, yyyy · h:mm a',
                      ).format(notification.createdAt.toLocal()),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    if (unread && !pending)
                      const Padding(
                        padding: EdgeInsets.only(top: 7),
                        child: Text(
                          'Tap to mark as read',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF008F80),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _categoryIcon(NotificationCategory category) => switch (category) {
    NotificationCategory.expense => Icons.receipt_long_outlined,
    NotificationCategory.budget => Icons.account_balance_wallet_outlined,
    NotificationCategory.goal => Icons.track_changes_outlined,
    NotificationCategory.unusualSpending => Icons.trending_up_rounded,
  };

  Widget _messageState(String message, {required VoidCallback action}) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: action,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );

  void _retryNotifications() => setState(() => _retryGeneration++);

  void _retryAuth() => setState(() {});

  Future<void> _markAsRead(AppNotification notification) async {
    setState(() => _markingRead.add(notification.id));
    try {
      await _notifications.markAsRead(notification.id);
    } on Object catch (error) {
      if (mounted) {
        final message = error is NotificationServiceException
            ? error.message
            : 'Unable to update this alert. Please try again.';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _markingRead.remove(notification.id));
    }
  }
}
