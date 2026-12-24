import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'theme/finance_theme.dart';

import 'screens/main_navigation.dart';
import 'screens/login_screen.dart';
import 'screens/email_verification_screen.dart';
import 'services/auth_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  runApp(const FinanceApp());
}

class FinanceApp extends StatelessWidget {
  const FinanceApp({super.key, this.home, this.authService});

  final Widget? home;
  final AuthService? authService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FinanceAI',
      debugShowCheckedModeBanner: false,
      theme: FinanceTheme.build(context),
      home: home ?? AuthGate(authService: authService ?? AuthService()),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.authService});

  final AuthService authService;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _isCheckingVerification = false;
  bool _isResendingVerification = false;

  bool _isGoogleUser(User user) {
    return user.providerData.any(
      (provider) => provider.providerId == 'google.com',
    );
  }

  Future<bool> _checkVerification(User user) async {
    if (_isGoogleUser(user)) {
      return true;
    }

    return widget.authService.checkEmailVerification();
  }

  Future<void> _handleCheckVerification() async {
    setState(() {
      _isCheckingVerification = true;
    });

    try {
      final isVerified = await _checkVerification(
        widget.authService.currentUser!,
      );

      if (!mounted) {
        return;
      }

      if (isVerified) {
        setState(() {});
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Your email is not verified yet. Please check your email.',
            ),
          ),
        );
      }
    } on AuthServiceException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isCheckingVerification = false;
        });
      }
    }
  }

  Future<void> _handleResendVerification() async {
    setState(() {
      _isResendingVerification = true;
    });

    try {
      await widget.authService.sendEmailVerification();

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Verification email sent again.')),
      );
    } on AuthServiceException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isResendingVerification = false;
        });
      }
    }
  }

  Future<void> _handleLogout() async {
    await widget.authService.signOut();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: widget.authService.authStateChanges,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(color: Color(0xFF00BFA5)),
            ),
          );
        }

        final user = snapshot.data;

        if (user == null) {
          return const LoginScreen();
        }

        if (_isGoogleUser(user)) {
          return const MainNavigation();
        }

        if (!user.emailVerified) {
          return EmailVerificationScreen(
            email: user.email ?? '',
            isChecking: _isCheckingVerification,
            isResending: _isResendingVerification,
            onCheckVerification: _handleCheckVerification,
            onResendEmail: _handleResendVerification,
            onLogout: _handleLogout,
          );
        }

        return const MainNavigation();
      },
    );
  }
}
