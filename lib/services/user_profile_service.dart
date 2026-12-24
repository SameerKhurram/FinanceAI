import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/user_profile.dart';

class UserProfileService {
  UserProfileService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _usersCollection =>
      _firestore.collection('users');

  Stream<UserProfile?> profileStream(String userId) {
    return _usersCollection.doc(userId).snapshots().map((snapshot) {
      if (!snapshot.exists) {
        return null;
      }
      return UserProfile.fromFirestore(snapshot);
    });
  }

  Future<UserProfile?> getProfile(String userId) async {
    final snapshot = await _usersCollection.doc(userId).get();
    if (!snapshot.exists) {
      return null;
    }
    return UserProfile.fromFirestore(snapshot);
  }

  Future<void> createProfile({
    required String userId,
    required String name,
    required String email,
  }) {
    final profile = UserProfile(
      id: userId,
      name: name.trim(),
      email: email.trim(),
    );

    return _usersCollection.doc(userId).set(profile.toCreateMap());
  }

  Future<void> createProfileIfMissing({
    required String userId,
    required String name,
    required String email,
  }) async {
    final profileReference = _usersCollection.doc(userId);
    final snapshot = await profileReference.get();

    if (snapshot.exists) {
      return;
    }

    await profileReference.set({
      'name': name.trim().isEmpty ? 'FinanceAI User' : name.trim(),
      'email': email.trim(),
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> updateName({required String userId, required String name}) {
    return _usersCollection.doc(userId).update({'name': name.trim()});
  }

  Future<void> updateInvestmentRiskPreference({
    required String userId,
    required String? preference,
  }) {
    return _usersCollection
        .doc(userId)
        .update(UserProfile.investmentRiskPreferenceUpdate(preference));
  }
}
