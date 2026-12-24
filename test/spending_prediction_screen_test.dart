import 'dart:convert';

import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/screens/home_screen.dart';
import 'package:ai_finance_app/screens/spending_prediction_screen.dart';
import 'package:ai_finance_app/services/spending_prediction_service.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

FinanceTransaction tx(int month, double amount) => FinanceTransaction(
  id: '',
  amount: amount,
  description: 'expense',
  category: 'Food',
  date: DateTime(2026, month, 2),
  type: TransactionType.expense,
);

final success = jsonEncode({
  'status': 'success',
  'target_month': '2026-04',
  'predicted_spending': 46000.25,
  'history_months': 18,
  'training_samples': 15,
  'model': 'linear_regression',
  'disclaimer': 'Prediction is an estimate based on historical spending.',
});

SpendingPredictionService service(http.Client client) =>
    SpendingPredictionService(
      httpClient: client,
      baseUrl: 'http://10.0.2.2:5000',
      idTokenProvider: () async => 'test-id-token',
    );

Widget screen(
  SpendingPredictionService predictionService,
  Future<List<FinanceTransaction>> Function() loader,
) => MaterialApp(
  home: SpendingPredictionScreen(
    predictionService: predictionService,
    transactionLoader: loader,
    referenceDate: DateTime(2026, 4, 10),
  ),
);

void main() {
  test('trend and insight rules include higher, lower and roughly same', () {
    expect(PredictionTrend.from(120, 100).label, contains('higher'));
    expect(PredictionTrend.from(120, 100).insight, contains('reviewing'));
    expect(PredictionTrend.from(80, 100).label, contains('lower'));
    expect(PredictionTrend.from(80, 100).insight, contains('Maintaining'));
    expect(
      PredictionTrend.from(102, 100).label,
      'About the same as last month',
    );
    expect(PredictionTrend.from(102, 100).insight, contains('monitoring'));
    expect(PredictionTrend.from(100, 0).changePercent, isNull);
  });

  testWidgets(
    'loading then success shows formatted result, recent months and chart',
    (tester) async {
      final client = MockClient((_) async => http.Response(success, 200));
      await tester.pumpWidget(
        screen(
          service(client),
          () async => [tx(1, 44000), tx(2, 45000), tx(3, 46000), tx(4, 90000)],
        ),
      );
      expect(find.text('Analyzing your spending history...'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('April 2026'), findsOneWidget);
      expect(find.text('PKR 46,000.25'), findsOneWidget);
      expect(
        find.textContaining('estimate based on historical spending'),
        findsOneWidget,
      );
      expect(find.text('March 2026'), findsOneWidget);
      expect(find.text('February 2026'), findsOneWidget);
      expect(find.text('January 2026'), findsOneWidget);
      expect(find.text('PKR 90,000'), findsNothing);
      expect(find.byType(BarChart), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('About the same as last month'),
        200,
      );
      expect(find.text('About the same as last month'), findsOneWidget);
    },
  );

  testWidgets('insufficient history shows counts and retry reloads', (
    tester,
  ) async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(
        jsonEncode({
          'status': 'insufficient_history',
          'code': 'INSUFFICIENT_HISTORY',
          'required_months': 18,
          'available_months': 6,
        }),
        422,
      );
    });
    await tester.pumpWidget(
      screen(service(client), () async => [tx(1, 10), tx(2, 20)]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Not Enough Spending History'), findsOneWidget);
    expect(
      find.textContaining('At least 18 completed months are required'),
      findsOneWidget,
    );
    expect(
      find.textContaining('You have 6 completed months'),
      findsOneWidget,
    );
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('non-consecutive recent history has clear state', (tester) async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'status': 'error',
          'code': 'NON_CONSECUTIVE_LATEST_MONTHS',
        }),
        422,
      ),
    );
    await tester.pumpWidget(screen(service(client), () async => [tx(1, 10)]));
    await tester.pumpAndSettle();
    expect(find.text('Prediction Unavailable'), findsOneWidget);
    expect(find.textContaining('missing month'), findsOneWidget);
  });

  testWidgets('network failure has retry and refresh reloads', (tester) async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      if (calls == 1) throw http.ClientException('offline');
      return http.Response(success, 200);
    });
    var loads = 0;
    await tester.pumpWidget(
      screen(service(client), () async {
        loads++;
        return [tx(3, 46000)];
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Prediction Service Unavailable'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('PKR 46,000.25'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh prediction'));
    await tester.pumpAndSettle();
    expect(loads, 3);
  });

  testWidgets('Home entry opens prediction screen', (tester) async {
    final client = MockClient((_) async => http.Response(success, 200));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SpendingPredictionEntry(
            destinationBuilder: (_) => SpendingPredictionScreen(
              predictionService: service(client),
              transactionLoader: () async => [tx(3, 46000)],
              referenceDate: DateTime(2026, 5, 10),
            ),
          ),
        ),
      ),
    );
    expect(find.text('AI Spending Prediction'), findsOneWidget);
    await tester.tap(find.text('View Prediction'));
    await tester.pumpAndSettle();
    expect(find.text('Predicted Spending'), findsOneWidget);
  });
}
