import 'dart:async';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/user_profile.dart';
import 'package:ai_finance_app/screens/investments_screen.dart';
import 'package:ai_finance_app/services/user_profile_service.dart';
import 'package:ai_finance_app/utils/investment_financial_summary.dart';
import 'package:ai_finance_app/utils/investment_suggestion_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FinanceTransaction _tx(String id, double amount, String type) =>
    FinanceTransaction(
      id: id,
      amount: amount,
      description: id,
      category: type == TransactionType.income ? 'Salary' : 'Education',
      date: DateTime.now(),
      type: type,
    );

class _ProfileService implements UserProfileService {
  _ProfileService(String? riskPreference) : _riskPreference = riskPreference;

  String? _riskPreference;
  final writes = <String?>[];
  final _updates = StreamController<UserProfile?>.broadcast();

  UserProfile _profile() => UserProfile.fromMap('test-user', {
    if (_riskPreference != null) 'investmentRiskPreference': _riskPreference,
  });

  @override
  Stream<UserProfile?> profileStream(String userId) async* {
    yield _profile();
    yield* _updates.stream;
  }

  @override
  Future<void> updateInvestmentRiskPreference({
    required String userId,
    required String? preference,
  }) async {
    writes.add(preference);
    _riskPreference = preference;
    _updates.add(_profile());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _show(
  WidgetTester tester, {
  Stream<List<FinanceTransaction>>? stream,
  Size size = const Size(800, 900),
  String? riskPreference = 'low',
  _ProfileService? profileService,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      home: InvestmentsScreen(
        transactionsStream: stream ?? Stream.value(const []),
        userProfileService: profileService ?? _ProfileService(riskPreference),
        userId: 'test-user',
        referenceDate: DateTime.now(),
      ),
    ),
  );
}

Future<void> _openCalculator(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Investment Return Calculator'),
    220,
    scrollable: _mainScrollable(),
  );
  await tester.pump(const Duration(milliseconds: 250));
}

Finder _mainScrollable() => find
    .descendant(
      of: find.byType(ListView).first,
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _expandCalculator(WidgetTester tester) async {
  await _openCalculator(tester);
  await tester.tap(find.text('Investment Return Calculator'));
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _calculate(
  WidgetTester tester, {
  required String amount,
  required String rate,
  required String years,
}) async {
  await tester.enterText(find.byType(TextFormField).at(0), amount);
  await tester.enterText(find.byType(TextFormField).at(1), rate);
  await tester.enterText(find.byType(TextFormField).at(2), years);
  await tester.pumpAndSettle();
  final position = tester.state<ScrollableState>(_mainScrollable()).position;
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Calculate'));
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _tapCalculate(WidgetTester tester) async {
  await tester.pumpAndSettle();
  final position = tester.state<ScrollableState>(_mainScrollable()).position;
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Calculate'));
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  testWidgets('shows loading while the transaction stream waits', (
    tester,
  ) async {
    final controller = StreamController<List<FinanceTransaction>>();
    await _show(tester, stream: controller.stream);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('PKR 630,750'), findsNothing);
    await _expandCalculator(tester);
    expect(find.byType(TextFormField), findsNWidgets(3));
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(controller.close());
  });

  testWidgets('empty state shows zero totals and explanatory messages', (
    tester,
  ) async {
    await _show(tester);
    await tester.pumpAndSettle();
    expect(find.text('No transactions recorded this month.'), findsOneWidget);
    expect(find.text('PKR 0'), findsNWidgets(3));
    expect(find.text('Monthly Income'), findsOneWidget);
    expect(find.text('Monthly Expenses'), findsOneWidget);
    expect(find.text('Compare Investment Options'), findsNothing);
    await _expandCalculator(tester);
    expect(find.byType(TextFormField), findsNWidgets(3));
  });

  testWidgets('shows income, expenses, and positive surplus from stream', (
    tester,
  ) async {
    await _show(
      tester,
      stream: Stream.value([
        _tx('salary', 100000, TransactionType.income),
        _tx('education', 60000, TransactionType.expense),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('PKR 40,000'), findsOneWidget);
    expect(find.text('PKR 100,000'), findsOneWidget);
    expect(find.text('PKR 60,000'), findsOneWidget);
    expect(find.text('Estimated Monthly Surplus'), findsOneWidget);
    expect(find.textContaining(DateTime.now().year.toString()), findsOneWidget);
    expect(
      find.textContaining('not necessarily money available to invest'),
      findsOneWidget,
    );
    expect(find.text('Compare Investment Options'), findsOneWidget);
    await _expandCalculator(tester);
    expect(find.byType(TextFormField), findsNWidgets(3));
    expect(find.text('Gold'), findsNothing);
    expect(find.text('KSE-100 Index'), findsNothing);
    expect(find.text('Total Portfolio Value'), findsNothing);
  });

  testWidgets('shows a deficit without presenting it as a positive surplus', (
    tester,
  ) async {
    await _show(
      tester,
      stream: Stream.value([
        _tx('salary', 10000, TransactionType.income),
        _tx('expenses', 20000, TransactionType.expense),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Estimated Monthly Deficit'), findsOneWidget);
    expect(find.text('PKR 10,000'), findsNWidgets(2));
    expect(find.textContaining('expenses exceed your income'), findsOneWidget);
    expect(find.text('Compare Investment Options'), findsNothing);
    await _expandCalculator(tester);
    expect(find.byType(TextFormField), findsNWidgets(3));
  });

  testWidgets('zero difference uses a neutral label', (tester) async {
    await _show(
      tester,
      stream: Stream.value([
        _tx('salary', 10000, TransactionType.income),
        _tx('expenses', 10000, TransactionType.expense),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Monthly Income and Expenses Balance'), findsOneWidget);
    expect(find.text('Estimated Monthly Surplus'), findsNothing);
    expect(find.text('Compare Investment Options'), findsNothing);
    await _expandCalculator(tester);
    expect(find.byType(TextFormField), findsNWidgets(3));
  });

  testWidgets('shows friendly error without financial values', (tester) async {
    await _show(tester, stream: Stream.error(Exception('unavailable')));
    await tester.pumpAndSettle();
    expect(
      find.text('Unable to load your transactions. Please try again.'),
      findsOneWidget,
    );
    expect(find.text('PKR 0'), findsNothing);
    expect(find.text('PKR 630,750'), findsNothing);
    await _expandCalculator(tester);
    expect(find.byType(TextFormField), findsNWidgets(3));
  });

  testWidgets('return calculator is collapsed by default and toggles', (
    tester,
  ) async {
    await _show(tester);
    await tester.pumpAndSettle();
    await _openCalculator(tester);
    expect(
      find.byKey(const ValueKey('investment-return-calculator-card')),
      findsOneWidget,
    );
    expect(find.byType(TextFormField), findsNothing);

    await tester.tap(find.text('Investment Return Calculator'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(3));

    await tester.tap(find.text('Investment Return Calculator'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNothing);
  });

  testWidgets('calculates hypothetical profit, loss, and neutral results', (
    tester,
  ) async {
    await _show(tester);
    await tester.pumpAndSettle();
    await _expandCalculator(tester);
    expect(
      find.text(
        'This calculator shows hypothetical results based on your assumptions. '
        'Actual investments may gain or lose value. Returns are not guaranteed. '
        'Fees, taxes, and inflation are not included.',
      ),
      findsOneWidget,
    );

    await _calculate(tester, amount: '100000', rate: '10', years: '3');
    expect(find.text('PKR 133,100'), findsOneWidget);
    final profit = tester.widget<Text>(find.text('PKR 33,100'));
    expect(profit.style?.color, const Color(0xFF00897B));

    await _calculate(tester, amount: '100000', rate: '-10', years: '2');
    expect(find.text('PKR 81,000'), findsOneWidget);
    final loss = tester.widget<Text>(find.text('-PKR 19,000'));
    expect(loss.style?.color, const Color(0xFFC45B45));

    await _calculate(tester, amount: '100000', rate: '0', years: '1');
    expect(find.text('PKR 100,000'), findsOneWidget);
    final neutral = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('investment-calculator-result-card')),
        matching: find.text('PKR 0'),
      ),
    );
    expect(neutral.style?.color, const Color(0xFF667085));
  });

  testWidgets('calculator shows friendly validation feedback', (tester) async {
    await _show(tester);
    await tester.pumpAndSettle();
    await _expandCalculator(tester);
    expect(find.text('Assumed Annual Growth / Loss (%)'), findsOneWidget);
    expect(
      find.text(
        'Enter a positive percentage for growth or a negative percentage to simulate a loss.',
      ),
      findsOneWidget,
    );
    await _tapCalculate(tester);
    expect(find.text('Investment amount is required.'), findsOneWidget);
    expect(find.text('Assumed annual return is required.'), findsOneWidget);
    expect(find.text('Investment duration is required.'), findsOneWidget);
    expect(find.text('Hypothetical Future Value'), findsNothing);

    await tester.enterText(find.byType(TextFormField).at(0), '0');
    await tester.enterText(find.byType(TextFormField).at(1), '101');
    await tester.enterText(find.byType(TextFormField).at(2), '1.5');
    await _tapCalculate(tester);
    expect(find.text('Amount must be at least PKR 1.'), findsOneWidget);
    expect(
      find.text('Annual return must be between -100% and 100%.'),
      findsOneWidget,
    );
    expect(find.text('Enter a whole number of years.'), findsOneWidget);
  });

  testWidgets('calculator remains readable on a narrow screen', (tester) async {
    await _show(tester, size: const Size(320, 740));
    await tester.pumpAndSettle();
    await _expandCalculator(tester);
    expect(find.byType(TextFormField), findsNWidgets(3));
    expect(tester.takeException(), isNull);
    await _calculate(tester, amount: '100000', rate: '-100', years: '1');
    expect(find.text('-PKR 100,000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stream changes update totals in place', (tester) async {
    final controller = StreamController<List<FinanceTransaction>>();
    await _show(tester, stream: controller.stream);
    controller.add([_tx('salary', 100000, TransactionType.income)]);
    await tester.pump();
    await tester.pump();
    expect(find.text('PKR 100,000'), findsNWidgets(2));
    controller.add([
      _tx('salary', 100000, TransactionType.income),
      _tx('bills', 25000, TransactionType.expense),
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.text('PKR 75,000'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(controller.close());
  });

  testWidgets('small width and long amounts stay within the screen', (
    tester,
  ) async {
    await _show(
      tester,
      size: const Size(320, 740),
      stream: Stream.value([_tx('salary', 9876543210, TransactionType.income)]),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Monthly Income'), findsOneWidget);
    expect(find.text('Monthly Expenses'), findsOneWidget);
    expect(find.textContaining('PKR 9,876,543,210'), findsNWidgets(2));
    await tester.scrollUntilVisible(
      find.text('Compare Investment Options'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Compare Investment Options'), findsOneWidget);
    for (final option in ['Savings Accounts', 'Money Market Mutual Funds']) {
      await tester.ensureVisible(find.text(option));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('comparison shows only the selected risk options and details', (
    tester,
  ) async {
    const options = {
      'low': ['Savings Accounts', 'Money Market Mutual Funds'],
      'medium': ['Diversified Mutual Funds', 'Government Securities'],
      'high': ['Equity Mutual Funds', 'Individual Stocks'],
    };
    for (final entry in options.entries) {
      await tester.pumpWidget(const SizedBox.shrink());
      await _show(
        tester,
        riskPreference: entry.key,
        stream: Stream.value([_tx('salary', 100000, TransactionType.income)]),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Compare Investment Options'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Compare Investment Options'), findsOneWidget);
      expect(
        find.byKey(ValueKey('investment-option-card-${entry.value[0]}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('investment-option-card-${entry.value[1]}')),
        findsOneWidget,
      );
      for (final option in entry.value) {
        expect(find.text(option), findsOneWidget);
      }
      for (final other in options.entries.where(
        (item) => item.key != entry.key,
      )) {
        for (final option in other.value) {
          expect(find.text(option), findsNothing);
        }
      }
      expect(
        find.text('LOW RISK'),
        entry.key == 'low' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('MEDIUM RISK'),
        entry.key == 'medium' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('HIGH RISK'),
        entry.key == 'high' ? findsOneWidget : findsNothing,
      );

      final suggestions = InvestmentSuggestionRules.evaluate(
        riskPreference: entry.key,
        summary: const InvestmentFinancialSummary(
          income: 100000,
          expenses: 0,
          transactionCount: 1,
        ),
      ).suggestions;
      expect(find.text('About'), findsNothing);
      await tester.tap(find.text(suggestions[0].name));
      await tester.pumpAndSettle();
      for (final detail in [
        suggestions[0].about,
        suggestions[0].potentialBenefit,
        suggestions[0].mainRisk,
        suggestions[0].liquidity,
      ]) {
        expect(find.text(detail), findsOneWidget);
      }
      expect(find.text('About'), findsOneWidget);
      await tester.ensureVisible(find.text(suggestions[1].name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(suggestions[1].name));
      await tester.pumpAndSettle();
      expect(find.text('About'), findsNWidgets(2));
      for (final detail in [
        suggestions[1].about,
        suggestions[1].potentialBenefit,
        suggestions[1].mainRisk,
        suggestions[1].liquidity,
      ]) {
        expect(find.text(detail), findsOneWidget);
      }
      await tester.ensureVisible(find.text(suggestions[0].name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(suggestions[0].name));
      await tester.pumpAndSettle();
      expect(find.text('About'), findsOneWidget);
      expect(find.text(suggestions[1].about), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(InvestmentSuggestionRules.disclaimer),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(InvestmentSuggestionRules.disclaimer), findsOneWidget);
    }
  });

  testWidgets('clearing risk preference removes the comparison', (
    tester,
  ) async {
    final profiles = _ProfileService(null);
    await _show(
      tester,
      riskPreference: null,
      profileService: profiles,
      stream: Stream.value([_tx('salary', 100000, TransactionType.income)]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Compare Investment Options'), findsNothing);
    await _expandCalculator(tester);
    expect(find.text('Investment Return Calculator'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(3));
    await tester.tap(find.text('Investment Return Calculator'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.scrollUntilVisible(
      find.text('Low'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(
      find.ancestor(of: find.text('Low'), matching: find.byType(InkWell)).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(profiles.writes, ['low']);
    await tester.scrollUntilVisible(
      find.text('Compare Investment Options'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Compare Investment Options'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Not Selected'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(
      find.ancestor(
        of: find.text('Not Selected'),
        matching: find.byType(TextButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(profiles.writes, ['low', null]);
    await tester.scrollUntilVisible(
      find.text('Investment Options to Explore'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Compare Investment Options'), findsNothing);
  });

  testWidgets('back action returns to the previous route', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => InvestmentsScreen(
                    transactionsStream: Stream.value(const []),
                  ),
                ),
              ),
              child: const Text('Open investments'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open investments'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Open investments'), findsOneWidget);
  });
}
