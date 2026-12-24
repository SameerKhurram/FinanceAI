import 'dart:async';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/models/user_profile.dart';
import 'package:ai_finance_app/screens/investments_screen.dart';
import 'package:ai_finance_app/services/user_profile_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProfileService implements UserProfileService {
  _ProfileService(Stream<UserProfile?> stream, {this.fail = false})
    : stream = stream.asBroadcastStream();
  final Stream<UserProfile?> stream;
  final bool fail;
  final List<String?> writes = [];
  final List<Completer<void>> gates = [];

  @override
  Stream<UserProfile?> profileStream(String userId) => stream;

  @override
  Future<void> updateInvestmentRiskPreference({
    required String userId,
    required String? preference,
  }) async {
    writes.add(preference);
    if (gates.length >= writes.length) await gates[writes.length - 1].future;
    if (fail) throw StateError('save failed');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

FinanceTransaction _income() => FinanceTransaction(
  id: 'salary',
  amount: 50000,
  description: 'Salary',
  category: 'Salary',
  date: DateTime.now(),
  type: TransactionType.income,
);

Future<void> _show(
  WidgetTester tester,
  _ProfileService service, {
  Stream<List<FinanceTransaction>>? transactions,
  double textScale = 1,
  Size size = const Size(800, 1200),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: InvestmentsScreen(
        transactionsStream: transactions ?? Stream.value([_income()]),
        userProfileService: service,
        userId: 'user-1',
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
}

Future<void> _tapRisk(WidgetTester tester, String label) async {
  final choice = find.text(label);
  await tester.ensureVisible(choice);
  await tester.tap(
    find.ancestor(of: choice, matching: find.byType(InkWell)).first,
  );
}

void main() {
  test(
    'profile parsing accepts supported risk values and ignores invalid values',
    () {
      for (final risk in ['low', 'medium', 'high']) {
        expect(
          UserProfile.fromMap('u', {
            'name': 'A',
            'email': 'a@example.test',
            'investmentRiskPreference': risk,
          }).investmentRiskPreference,
          risk,
        );
      }
      expect(
        UserProfile.fromMap('u', {
          'investmentRiskPreference': 'aggressive-max',
        }).investmentRiskPreference,
        isNull,
      );
      expect(UserProfile.fromMap('u', {}).investmentRiskPreference, isNull);
    },
  );

  test('profile update map touches only risk field and null clears it', () {
    expect(UserProfile.investmentRiskPreferenceUpdate('low'), {
      'investmentRiskPreference': 'low',
    });
    final clear = UserProfile.investmentRiskPreferenceUpdate(null);
    expect(clear.keys, {'investmentRiskPreference'});
    expect(clear['investmentRiskPreference'], isNotNull);
  });

  testWidgets(
    'unselected preference shows prompt and clear is available after selection',
    (tester) async {
      final service = _ProfileService(Stream.value(null));
      await _show(tester, service);
      expect(
        find.text('Select your risk preference to explore investment options.'),
        findsOneWidget,
      );
      expect(find.text('Savings Accounts'), findsNothing);
      await _tapRisk(tester, 'Low');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(service.writes, ['low']);
      expect(find.text('Savings Accounts'), findsOneWidget);
      expect(find.text('Money Market Mutual Funds'), findsOneWidget);
      expect(find.text('LOW RISK'), findsOneWidget);
      expect(find.byType(ExpansionTile), findsNWidgets(2));
      expect(find.text('Potential Benefit'), findsNothing);
      expect(find.text('Main Risk'), findsNothing);
      expect(find.text('Liquidity / Time Horizon'), findsNothing);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      await tester.ensureVisible(find.text('Not Selected'));
      await tester.tap(find.text('Not Selected'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(service.writes, ['low', null]);
      expect(
        find.text('Select your risk preference to explore investment options.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('save failure does not leave the unsaved risk selected', (
    tester,
  ) async {
    final service = _ProfileService(Stream.value(null), fail: true);
    await _show(tester, service);
    await _tapRisk(tester, 'High');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(
      find.text(
        'Could not save your risk preference. Your last saved choice is unchanged.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Select your risk preference to explore investment options.'),
      findsOneWidget,
    );
    expect(find.text('Equity Mutual Funds'), findsNothing);
  });

  testWidgets('rapid changes serialize writes and keep the latest selection', (
    tester,
  ) async {
    final service = _ProfileService(Stream.value(null));
    service.gates.addAll([Completer<void>(), Completer<void>()]);
    await _show(tester, service);
    await _tapRisk(tester, 'Low');
    await tester.pump();
    await _tapRisk(tester, 'Medium');
    await tester.pump();
    expect(service.writes, ['low']);
    service.gates[0].complete();
    await tester.pump();
    await tester.pump();
    expect(service.writes, ['low', 'medium']);
    service.gates[1].complete();
    await tester.pumpAndSettle();
    expect(find.text('Diversified Mutual Funds'), findsOneWidget);
    expect(find.text('Government Securities'), findsOneWidget);
    expect(find.text('MEDIUM RISK'), findsOneWidget);
  });

  testWidgets(
    'deficit and empty history show cautious guidance without options',
    (tester) async {
      final service = _ProfileService(
        Stream.value(
          UserProfile.fromMap('u', {'investmentRiskPreference': 'high'}),
        ),
      );
      await _show(
        tester,
        service,
        transactions: Stream.value([
          _income(),
          FinanceTransaction(
            id: 'bill',
            amount: 80000,
            description: 'Bill',
            category: 'Other',
            date: DateTime.now(),
            type: TransactionType.expense,
          ),
        ]),
      );
      expect(
        find.textContaining('focus on financial stability'),
        findsOneWidget,
      );
      expect(find.text('Individual Stocks'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await _show(tester, service, transactions: Stream.value(const []));
      expect(
        find.textContaining('Not enough financial information yet'),
        findsOneWidget,
      );
      expect(find.text('Equity Mutual Funds'), findsNothing);
    },
  );

  testWidgets('risk options and cards fit narrow screens with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    final service = _ProfileService(
      Stream.value(
        UserProfile.fromMap('u', {'investmentRiskPreference': 'high'}),
      ),
    );
    await _show(tester, service, textScale: 1.6, size: const Size(320, 740));
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Individual Stocks'), findsOneWidget);
    expect(find.text('HIGH RISK'), findsOneWidget);
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
