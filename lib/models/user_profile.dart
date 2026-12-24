import 'package:cloud_firestore/cloud_firestore.dart';

class UserProfile {
  const UserProfile({
    required this.id,
    required this.name,
    required this.email,
    this.createdAt,
    this.investmentRiskPreference,
  });

  final String id;
  final String name;
  final String email;
  final DateTime? createdAt;
  final String? investmentRiskPreference;

  static const investmentRiskPreferences = {'low', 'medium', 'high'};

  static Map<String, Object> investmentRiskPreferenceUpdate(
    String? preference,
  ) {
    if (preference != null && !investmentRiskPreferences.contains(preference)) {
      throw ArgumentError.value(preference, 'preference');
    }
    return {'investmentRiskPreference': preference ?? FieldValue.delete()};
  }

  factory UserProfile.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    return UserProfile.fromMap(snapshot.id, snapshot.data() ?? {});
  }

  factory UserProfile.fromMap(String id, Map<String, dynamic> data) {
    final createdAtValue = data['createdAt'];
    final riskPreference = data['investmentRiskPreference'];

    return UserProfile(
      id: id,
      name: data['name'] as String? ?? '',
      email: data['email'] as String? ?? '',
      createdAt: createdAtValue is Timestamp ? createdAtValue.toDate() : null,
      investmentRiskPreference:
          riskPreference is String &&
              investmentRiskPreferences.contains(riskPreference)
          ? riskPreference
          : null,
    );
  }

  Map<String, dynamic> toCreateMap() {
    return {
      'name': name,
      'email': email,
      'createdAt': FieldValue.serverTimestamp(),
    };
  }
}
