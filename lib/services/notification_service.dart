import 'dart:developer' as developer;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/app_notification.dart';
import '../models/notification_preferences.dart';

class NotificationService {
  NotificationService({
    FirebaseFirestore? firestore,
    FirebaseAuth? firebaseAuth,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _firebaseAuth;

  CollectionReference<Map<String, dynamic>> get _notifications =>
      _userDocument.collection('notifications');

  DocumentReference<Map<String, dynamic>> get _preferences =>
      _userDocument.collection('notificationSettings').doc('preferences');

  DocumentReference<Map<String, dynamic>> get _userDocument {
    final user = _firebaseAuth.currentUser;
    if (user == null) {
      throw const NotificationServiceException(
        'Please sign in to access notifications.',
      );
    }
    return _firestore.collection('users').doc(user.uid);
  }

  Stream<List<AppNotification>> watchNotifications() async* {
    try {
      await for (final snapshot
          in _notifications
              .orderBy('createdAt', descending: true)
              .snapshots()) {
        final validNotifications = <AppNotification>[];
        for (final document in snapshot.docs) {
          try {
            validNotifications.add(
              AppNotification.fromMap(document.id, document.data()),
            );
          } on FormatException {
            developer.log(
              'Skipped malformed notification data.',
              name: 'NotificationService',
            );
          }
        }
        yield validNotifications;
      }
    } catch (error) {
      throw _convertError(error);
    }
  }

  Future<bool> createIfAbsent(AppNotification notification) async {
    try {
      final deterministicId = AppNotification.documentIdForKey(
        notification.deduplicationKey,
      );
      if (notification.id != deterministicId) {
        throw const NotificationServiceException(
          'Notification ID must match its deduplication key.',
        );
      }
      final reference = _notifications.doc(deterministicId);
      return await _firestore.runTransaction<bool>((transaction) async {
        final existing = await transaction.get(reference);
        if (existing.exists) return false;
        transaction.set(reference, {
          ...notification.toMap(),
          'createdAt': FieldValue.serverTimestamp(),
        });
        return true;
      });
    } catch (error) {
      throw _convertError(error);
    }
  }

  Future<void> markAsRead(String notificationId) async {
    if (notificationId.trim().isEmpty) {
      throw const NotificationServiceException('Invalid notification ID.');
    }
    try {
      await _notifications.doc(notificationId).update({
        'readAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      throw _convertError(error);
    }
  }

  Future<NotificationPreferences> getPreferences() async {
    try {
      final snapshot = await _preferences.get();
      return NotificationPreferences.fromMap(snapshot.data());
    } catch (error) {
      throw _convertError(error);
    }
  }

  Future<void> updatePreferences(NotificationPreferences preferences) async {
    try {
      await _preferences.set(preferences.toMap());
    } catch (error) {
      throw _convertError(error);
    }
  }

  NotificationServiceException _convertError(Object error) {
    if (error is NotificationServiceException) return error;
    developer.log('Notification operation failed', name: 'NotificationService');
    if (error is FormatException) {
      return const NotificationServiceException(
        'Stored notification data is invalid.',
      );
    }
    if (error is FirebaseException) {
      if (error.code == 'permission-denied') {
        return const NotificationServiceException(
          'You do not have permission to access these notifications.',
        );
      }
      if (error.code == 'unavailable' || error.code == 'deadline-exceeded') {
        return const NotificationServiceException(
          'Network error. Check your connection and try again.',
        );
      }
    }
    return const NotificationServiceException(
      'Unable to access notifications. Please try again.',
    );
  }
}

class NotificationServiceException implements Exception {
  const NotificationServiceException(this.message);
  final String message;
  @override
  String toString() => message;
}
