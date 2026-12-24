import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ai_finance_app/models/finance_transaction.dart';
import 'package:ai_finance_app/services/spending_prediction_service.dart';

FinanceTransaction tx(
  DateTime date,
  double amount, {
  String type = TransactionType.expense,
}) => FinanceTransaction(
  id: '',
  amount: amount,
  description: 'PRIVATE DESCRIPTION',
  category: 'Food',
  merchant: 'PRIVATE MERCHANT',
  date: date,
  type: type,
);

const success = {
  'status': 'success',
  'target_month': '2026-03',
  'predicted_spending': 45855.34,
  'history_months': 18,
  'training_samples': 15,
  'model': 'linear_regression',
  'disclaimer': 'Prediction is an estimate based on historical spending.',
};

void main() {
  final transactions = [
    tx(DateTime(2026, 2, 2), 200),
    tx(DateTime(2026, 1, 2), 100),
    tx(DateTime(2026, 2, 3), 1000, type: TransactionType.income),
    tx(DateTime(2026, 3, 1), 500),
  ];
  final today = DateTime(2026, 3, 15);
  SpendingPredictionService service(http.Client client) =>
      SpendingPredictionService(
        httpClient: client,
        baseUrl: 'http://10.0.2.2:5000',
        timeout: const Duration(milliseconds: 30),
        idTokenProvider: () async => 'test-id-token',
      );

  test('POSTs sorted monthly totals only and parses decimal success', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/predictions/next-month');
      expect(request.headers['Content-Type'], 'application/json');
      expect(request.headers['Authorization'], 'Bearer test-id-token');
      expect(jsonDecode(request.body), {
        'monthly_spending': [
          {'month': '2026-01', 'amount': 100.0},
          {'month': '2026-02', 'amount': 200.0},
        ],
      });
      expect(request.body, isNot(contains('PRIVATE')));
      return http.Response(jsonEncode(success), 200);
    });
    final result = await service(
      client,
    ).predictFromTransactions(transactions, referenceDate: today);
    expect(result.predictedSpending, 45855.34);
    expect(result.disclaimer, contains('estimate'));
  });

  for (final pair in [
    ('INSUFFICIENT_HISTORY', PredictionFailureKind.insufficientHistory),
    ('NON_CONSECUTIVE_LATEST_MONTHS', PredictionFailureKind.invalidHistory),
    ('INVALID_AMOUNT', PredictionFailureKind.invalidHistory),
  ]) {
    test('handles ${pair.$1}', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'status': 'error',
            'code': pair.$1,
            'message': 'backend detail',
          }),
          422,
        ),
      );
      await expectLater(
        service(
          client,
        ).predictFromTransactions(transactions, referenceDate: today),
        throwsA(
          isA<PredictionServiceException>()
              .having((e) => e.kind, 'kind', pair.$2)
              .having((e) => e.code, 'code', pair.$1),
        ),
      );
    });
  }

  test('handles HTTP 400 validation and HTTP 500 server failure', () async {
    for (final status in [400, 500]) {
      final client = MockClient(
        (_) async => http.Response(jsonEncode({'code': 'FAIL'}), status),
      );
      await expectLater(
        service(
          client,
        ).predictFromTransactions(transactions, referenceDate: today),
        throwsA(
          isA<PredictionServiceException>().having(
            (e) => e.kind,
            'kind',
            status == 400
                ? PredictionFailureKind.invalidHistory
                : PredictionFailureKind.server,
          ),
        ),
      );
    }
  });

  test('handles timeout', () async {
    final client = MockClient((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return http.Response(jsonEncode(success), 200);
    });
    await expectLater(
      service(
        client,
      ).predictFromTransactions(transactions, referenceDate: today),
      throwsA(
        isA<PredictionServiceException>().having(
          (e) => e.kind,
          'kind',
          PredictionFailureKind.network,
        ),
      ),
    );
  });

  test('handles network failure', () async {
    final client = MockClient(
      (_) async => throw http.ClientException('offline'),
    );
    await expectLater(
      service(
        client,
      ).predictFromTransactions(transactions, referenceDate: today),
      throwsA(
        isA<PredictionServiceException>().having(
          (e) => e.kind,
          'kind',
          PredictionFailureKind.network,
        ),
      ),
    );
  });

  test('rejects malformed JSON and malformed success fields', () async {
    for (final body in [
      'broken',
      jsonEncode({...success}..remove('disclaimer')),
      jsonEncode({...success, 'predicted_spending': '45855.34'}),
    ]) {
      final client = MockClient((_) async => http.Response(body, 200));
      await expectLater(
        service(
          client,
        ).predictFromTransactions(transactions, referenceDate: today),
        throwsA(
          isA<PredictionServiceException>().having(
            (e) => e.kind,
            'kind',
            PredictionFailureKind.malformedResponse,
          ),
        ),
      );
    }
  });
}
