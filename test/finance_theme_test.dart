import 'package:ai_finance_app/screens/add_expense_screen.dart';
import 'package:ai_finance_app/screens/transaction_hub_screen.dart';
import 'package:ai_finance_app/theme/finance_theme.dart';
import 'package:ai_finance_app/widgets/finance_form_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('brand colors and white-text contrast remain consistent', () {
    expect(FinanceTheme.brandGradient.colors, [
      const Color(0xFF00BFA5),
      const Color(0xFF2196F3),
    ]);
    for (final color in FinanceTheme.actionGradient.colors) {
      expect(1.05 / (color.computeLuminance() + 0.05), greaterThan(4.5));
    }
  });

  testWidgets('gradient app bar has readable title, icons and status bar', (
    tester,
  ) async {
    var pressed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: FinanceGradientAppBar(
            title: const Text('Records'),
            actions: [
              IconButton(
                onPressed: () => pressed = true,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
      ),
    );
    final bar = tester.widget<AppBar>(find.byType(AppBar));
    expect(bar.foregroundColor, Colors.white);
    expect(bar.iconTheme?.color, Colors.white);
    expect(bar.systemOverlayStyle, SystemUiOverlayStyle.light);
    final space = bar.flexibleSpace! as DecoratedBox;
    expect(
      (space.decoration as BoxDecoration).gradient,
      FinanceTheme.brandGradient,
    );
    await tester.tap(find.byIcon(Icons.refresh));
    expect(pressed, isTrue);
  });

  testWidgets('primary and secondary actions retain their interactions', (
    tester,
  ) async {
    var count = 0;
    await tester.pumpWidget(
      Builder(
        builder: (context) => MaterialApp(
          theme: FinanceTheme.build(context),
          home: Scaffold(
            body: Column(
              children: [
                FinancePrimaryButton(label: 'Save', onPressed: () => count++),
                const FinancePrimaryButton(label: 'Disabled', onPressed: null),
                OutlinedButton(
                  onPressed: () => count++,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Save'));
    await tester.tap(find.text('Cancel'));
    await tester.tap(find.text('Disabled'));
    expect(count, 2);
  });

  testWidgets('Records uses the gradient header and retains its actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TransactionHubScreen(transactionsStream: Stream.value([])),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FinanceGradientAppBar), findsOneWidget);
    expect(find.text('Records'), findsOneWidget);
    expect(find.text('Scan SMS'), findsOneWidget);
    expect(find.text('Import CSV'), findsOneWidget);
  });

  testWidgets('transaction form remains usable at narrow width and larger text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.4),
          ),
          child: child!,
        ),
        home: const AddExpenseScreen(),
      ),
    );
    await tester.tap(find.text('Income'));
    await tester.pumpAndSettle();
    expect(find.text('Add Transaction'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
