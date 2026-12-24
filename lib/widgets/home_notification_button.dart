import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/app_notification.dart';
import '../services/notification_service.dart';

class HomeNotificationButton extends StatelessWidget {
  const HomeNotificationButton({
    super.key,
    required this.onPressed,
    this.firebaseAuth,
    this.notificationService,
  });

  final VoidCallback onPressed;
  final FirebaseAuth? firebaseAuth;
  final NotificationService? notificationService;

  @override
  Widget build(BuildContext context) {
    final auth = firebaseAuth ?? FirebaseAuth.instance;
    return StreamBuilder<User?>(
      stream: auth.authStateChanges(),
      initialData: auth.currentUser,
      builder: (context, authSnapshot) {
        final user = authSnapshot.data;
        if (user == null) return _button(0);
        return StreamBuilder<List<AppNotification>>(
          key: ValueKey(user.uid),
          stream:
              (notificationService ?? NotificationService(firebaseAuth: auth))
                  .watchNotifications(),
          builder: (context, snapshot) {
            final unreadCount =
                snapshot.data
                    ?.where((notification) => notification.readAt == null)
                    .length ??
                0;
            return _button(unreadCount);
          },
        );
      },
    );
  }

  Widget _button(int unreadCount) => IconButton(
    tooltip: unreadCount == 0 ? 'Alerts' : '$unreadCount unread alerts',
    onPressed: onPressed,
    icon: Stack(
      clipBehavior: Clip.none,
      children: [
        const Icon(Icons.notifications_none),
        if (unreadCount > 0)
          Positioned(
            right: -7,
            top: -6,
            child: Container(
              constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: const BoxDecoration(
                color: Color(0xFFE53935),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                unreadCount > 9 ? '9+' : '$unreadCount',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
