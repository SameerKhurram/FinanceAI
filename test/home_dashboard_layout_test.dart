import 'dart:async';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/screens/home_screen.dart';
import 'package:ai_finance_app/screens/spending_prediction_screen.dart';
import 'package:ai_finance_app/theme/finance_theme.dart';
import 'package:firebase_core/firebase_core.dart';
// FlutterFire's test interfaces provide in-memory plugin mocks.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _SignedOutAuth extends FirebaseAuthPlatform {
  @override
  FirebaseAuthPlatform delegateFor({required FirebaseApp app}) => this;

  @override
  FirebaseAuthPlatform setInitialValues({
    dynamic currentUser,
    String? languageCode,
  }) => this;

  @override
  UserPlatform? get currentUser => null;

  @override
  Stream<UserPlatform?> authStateChanges() => Stream.value(null);
}

void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks();
    FirebaseAuthPlatform.instance = _SignedOutAuth();
    await Firebase.initializeApp();
  });

  testWidgets('protected dashboard and revised sections retain their order', (
    tester,
  ) async {
    final now = DateTime.now();
    await tester.pumpWidget(
      MaterialApp(
        home: buildHomeDashboardForTesting([
          FinanceTransaction(
            id: 'food',
            amount: 1000,
            description: 'Lunch',
            category: 'Food',
            date: now,
            type: TransactionType.expense,
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in [
      "This Month's Spending",
      "Today's Spending",
      "This Week's Spending",
      'Spending Categories',
      'AI Spending Prediction',
      'View Prediction',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(
      tester.getTopLeft(find.text('Spending Categories')).dy,
      lessThan(tester.getTopLeft(find.text('AI Spending Prediction')).dy),
    );
    expect(find.textContaining('You recorded'), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('You recorded')).dy -
          tester.getBottomLeft(find.byType(SpendingPredictionEntry)).dy,
      32,
    );
    expect(find.text('Monthly History'), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('You recorded')).dy,
      lessThan(tester.getTopLeft(find.text('Monthly History')).dy),
    );
    expect(find.text('CSV'), findsNothing);
    expect(find.text('SMS'), findsNothing);
    expect(find.text('Recent Transactions'), findsNothing);
    expect(find.text('See all'), findsNothing);
  });

  testWidgets('dashboard history consumes the supplied stream only', (
    tester,
  ) async {
    var subscriptions = 0;
    final controller = StreamController<List<FinanceTransaction>>.broadcast(
      onListen: () => subscriptions++,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: StreamBuilder<List<FinanceTransaction>>(
          stream: controller.stream,
          builder: (context, snapshot) =>
              buildHomeDashboardForTesting(snapshot.data ?? const []),
        ),
      ),
    );
    controller.add([]);
    await tester.pumpAndSettle();
    expect(find.text('Monthly History'), findsOneWidget);
    expect(subscriptions, 1);
    await tester.pumpWidget(const SizedBox());
    unawaited(controller.close());
  });

  testWidgets(
    'FinanceAI theme preserves the protected Home gradient and labels',
    (tester) async {
      await tester.pumpWidget(
        Builder(
          builder: (context) => MaterialApp(
            theme: FinanceTheme.build(context),
            home: buildHomeDashboardForTesting([]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in [
        "This Month's Spending",
        "Today's Spending",
        "This Week's Spending",
        'Spending Categories',
        'AI Spending Prediction',
        'Monthly History',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      final gradientCards = tester.widgetList<Container>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).gradient is LinearGradient,
        ),
      );
      expect(
        gradientCards.any(
          (card) =>
              ((card.decoration as BoxDecoration).gradient as LinearGradient)
                  .colors
                  .toString() ==
              FinanceTheme.brandGradient.colors.toString(),
        ),
        isTrue,
      );
    },
  );

  testWidgets('prediction action opens existing prediction screen', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: buildHomeDashboardForTesting([])),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Add expenses or import transactions to see your weekly spending.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('View Prediction'));
    await tester.tap(find.text('View Prediction'));
    await tester.pumpAndSettle();
    expect(find.byType(SpendingPredictionScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('AI Spending Prediction'), findsOneWidget);
  });
}
