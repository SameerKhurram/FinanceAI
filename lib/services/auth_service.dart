import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'user_profile_service.dart';

class AuthService {
  AuthService({
    FirebaseAuth? firebaseAuth,
    GoogleSignIn? googleSignIn,
    UserProfileService? userProfileService,
  }) : _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance,
       _googleSignIn = googleSignIn ?? GoogleSignIn.instance,
       _userProfileService = userProfileService ?? UserProfileService();

  final FirebaseAuth _firebaseAuth;
  final GoogleSignIn _googleSignIn;
  final UserProfileService _userProfileService;
  bool _isGoogleSignInInitialized = false;

  User? get currentUser => _firebaseAuth.currentUser;

  Stream<User?> get authStateChanges => _firebaseAuth.authStateChanges();

  Future<UserCredential> signUpWithEmail({
    required String name,
    required String email,
    required String password,
  }) async {
    try {
      final credential = await _firebaseAuth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );

      final user = credential.user;
      if (user == null) {
        throw const AuthServiceException(
          'Account created, but the signed-in user could not be loaded.',
        );
      }

      await user.updateDisplayName(name.trim());
      await _userProfileService.createProfile(
        userId: user.uid,
        name: name,
        email: user.email ?? email,
      );

      return credential;
    } on FirebaseAuthException catch (error) {
      throw AuthServiceException.fromFirebaseAuth(error);
    } on AuthServiceException {
      rethrow;
    } on Object {
      throw const AuthServiceException(
        'Account created, but the profile could not be saved. Please try again.',
      );
    }
  }

  Future<UserCredential> signInWithEmail({
    required String email,
    required String password,
  }) async {
    try {
      final credential = await _firebaseAuth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = credential.user;

      if (user != null) {
        await _userProfileService.createProfileIfMissing(
          userId: user.uid,
          name: user.displayName ?? 'FinanceAI User',
          email: user.email ?? email,
        );
      }

      return credential;
    } on FirebaseAuthException catch (error) {
      throw AuthServiceException.fromFirebaseAuth(error);
    } on AuthServiceException {
      rethrow;
    } on Object {
      throw const AuthServiceException('Login failed. Please try again.');
    }
  }

  Future<UserCredential> signInWithGoogle() async {
    try {
      await _initializeGoogleSignIn();

      if (!_googleSignIn.supportsAuthenticate()) {
        throw const AuthServiceException(
          'Google Sign-In is not supported on this platform.',
        );
      }

      final googleUser = await _googleSignIn.authenticate();
      final googleAuth = googleUser.authentication;
      final idToken = googleAuth.idToken;

      if (idToken == null) {
        throw const AuthServiceException(
          'Google Sign-In did not return a valid token. Please try again.',
        );
      }

      final credential = GoogleAuthProvider.credential(idToken: idToken);
      final userCredential = await _firebaseAuth.signInWithCredential(
        credential,
      );
      final firebaseUser = userCredential.user;

      if (firebaseUser == null) {
        throw const AuthServiceException(
          'Google Sign-In completed, but the Firebase user could not be loaded.',
        );
      }

      await _userProfileService.createProfileIfMissing(
        userId: firebaseUser.uid,
        name: firebaseUser.displayName ?? googleUser.displayName ?? '',
        email: firebaseUser.email ?? googleUser.email,
      );

      return userCredential;
    } on FirebaseAuthException catch (error) {
      throw AuthServiceException.fromFirebaseAuth(error);
    } on GoogleSignInException catch (error) {
      throw AuthServiceException.fromGoogleSignIn(error);
    } on AuthServiceException {
      rethrow;
    } on Object {
      throw const AuthServiceException(
        'Google Sign-In failed. Please try again.',
      );
    }
  }

  Future<void> signOut() async {
    await Future.wait([_firebaseAuth.signOut(), _signOutFromGoogle()]);
  }

  Future<void> _initializeGoogleSignIn() async {
    if (_isGoogleSignInInitialized) {
      return;
    }

    await _googleSignIn.initialize();
    _isGoogleSignInInitialized = true;
  }

  Future<void> _signOutFromGoogle() async {
    try {
      await _initializeGoogleSignIn();
      await _googleSignIn.signOut();
    } on Object {
      // Firebase sign-out is the source of truth; Google sign-out can fail
      // when no Google account was used in the current session.
    }
  }

    Future<void> sendEmailVerification() async {
    final user = _firebaseAuth.currentUser;

    if (user == null) {
      throw const AuthServiceException(
        'No signed-in user found.',
      );
    }

    if (user.emailVerified) {
      return;
    }

    try {
      await user.sendEmailVerification();
    } on FirebaseAuthException catch (error) {
      throw AuthServiceException.fromFirebaseAuth(error);
    } on Object {
      throw const AuthServiceException(
        'Unable to send verification email. Please try again.',
      );
    }
  }

  Future<bool> checkEmailVerification() async {
    final user = _firebaseAuth.currentUser;

    if (user == null) {
      return false;
    }

    try {
      await user.reload();

      final refreshedUser = _firebaseAuth.currentUser;

      return refreshedUser?.emailVerified ?? false;
    } on FirebaseAuthException catch (error) {
      throw AuthServiceException.fromFirebaseAuth(error);
    } on Object {
      throw const AuthServiceException(
        'Unable to check email verification status. Please try again.',
      );
    }
  }

    Future<void> sendPasswordResetEmail({
    required String email,
  }) async {
    try {
      await _firebaseAuth.sendPasswordResetEmail(
        email: email.trim(),
      );
    } on FirebaseAuthException catch (error) {
      throw AuthServiceException.fromFirebaseAuth(error);
    } on Object {
      throw const AuthServiceException(
        'Unable to send password reset email. Please try again.',
      );
    }
  }


}

class AuthServiceException implements Exception {
  const AuthServiceException(this.message);

  final String message;

  factory AuthServiceException.fromFirebaseAuth(FirebaseAuthException error) {
    switch (error.code) {
      case 'invalid-email':
        return const AuthServiceException(
          'Please enter a valid email address.',
        );
      case 'user-disabled':
        return const AuthServiceException(
          'This account has been disabled. Please contact support.',
        );
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return const AuthServiceException(
          'The email or password is incorrect.',
        );
      case 'email-already-in-use':
        return const AuthServiceException(
          'An account already exists for this email address.',
        );
      case 'weak-password':
        return const AuthServiceException('Please choose a stronger password.');
      case 'network-request-failed':
        return const AuthServiceException(
          'Network error. Please check your internet connection and try again.',
        );
      case 'account-exists-with-different-credential':
        return const AuthServiceException(
          'This email is already linked to another sign-in method.',
        );
      default:
        return const AuthServiceException(
          'Authentication failed. Please try again.',
        );
    }
  }

  factory AuthServiceException.fromGoogleSignIn(GoogleSignInException error) {
    if (error.code == GoogleSignInExceptionCode.canceled) {
      return const AuthServiceException('Google Sign-In was cancelled.');
    }

    return const AuthServiceException(
      'Google Sign-In failed. Please try again.',
    );
  }

  @override
  String toString() => message;
}
