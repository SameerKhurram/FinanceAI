import 'dart:async';
import 'dart:convert';

import 'package:ai_finance_app/services/chat_api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('sends authenticated general chat without a summary', () async {
    final client = MockClient((request) async {
      expect(request.url.toString(), 'http://127.0.0.1:5000/api/v1/chat');
      expect(request.headers['authorization'], 'Bearer test-token');
      expect(request.headers['content-type'], contains('application/json'));
      expect(jsonDecode(request.body), {
        'message': 'What is an emergency fund?',
      });
      return http.Response(
        jsonEncode({'reply': 'A fund for unexpected costs.'}),
        200,
      );
    });
    final service = ChatApiService(
      getIdToken: () async => 'test-token',
      httpClient: client,
      baseUrl: 'http://127.0.0.1:5000/',
    );
    expect(
      await service.sendMessage('What is an emergency fund?'),
      'A fund for unexpected costs.',
    );
  });

  test(
    'sends a financial summary without adding identity or raw records',
    () async {
      final summary = {
        'currency': 'PKR',
        'period': '2026-11',
        'cash_flow': {
          'state': 'available',
          'income': 100000.0,
          'expenses': 25000.0,
          'surplus': 75000.0,
        },
      };
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body, {
          'message': 'How much did I spend this month?',
          'summary': summary,
        });
        expect(request.body, isNot(contains('uid')));
        expect(request.body, isNot(contains('transactions')));
        expect(request.body, isNot(contains('merchant')));
        return http.Response(jsonEncode({'reply': 'PKR 25,000'}), 200);
      });
      final service = ChatApiService(
        getIdToken: () async => 'test-token',
        httpClient: client,
      );
      expect(
        await service.sendMessage(
          'How much did I spend this month?',
          summary: summary,
        ),
        'PKR 25,000',
      );
    },
  );

  test('does not send without an authenticated user', () async {
    var sent = false;
    var summaryLoaded = false;
    final service = ChatApiService(
      getIdToken: () async => null,
      httpClient: MockClient((_) async {
        sent = true;
        return http.Response('{}', 200);
      }),
    );
    await expectLater(
      service.sendMessage(
        'Hello',
        loadSummary: () async {
          summaryLoaded = true;
          return const {'currency': 'PKR'};
        },
      ),
      throwsA(isA<ChatApiException>()),
    );
    expect(sent, isFalse);
    expect(summaryLoaded, isFalse);
  });

  test('maps backend HTTP error messages without exposing the token', () async {
    final service = ChatApiService(
      getIdToken: () async => 'private-token',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({'status': 'error', 'message': 'The AI service is busy.'}),
          429,
        ),
      ),
    );
    try {
      await service.sendMessage('Hello');
      fail('Expected a rate limit error');
    } on ChatApiException catch (error) {
      expect(error.statusCode, 429);
      expect(error.message, 'The AI service is busy.');
      expect(error.message, isNot(contains('private-token')));
    }
  });

  test(
    'handles backend status codes and malformed successful replies',
    () async {
      for (final code in [400, 401, 429, 502, 503, 504]) {
        final service = ChatApiService(
          getIdToken: () async => 'token',
          httpClient: MockClient(
            (_) async => http.Response(jsonEncode({'status': 'error'}), code),
          ),
        );
        await expectLater(
          service.sendMessage('Hello'),
          throwsA(isA<ChatApiException>()),
        );
      }
      final invalid = ChatApiService(
        getIdToken: () async => 'token',
        httpClient: MockClient(
          (_) async => http.Response('{"other":true}', 200),
        ),
      );
      await expectLater(
        invalid.sendMessage('Hello'),
        throwsA(isA<ChatApiException>()),
      );
    },
  );

  test('handles timeout and connection failures', () async {
    final timeoutService = ChatApiService(
      getIdToken: () async => 'token',
      timeout: const Duration(milliseconds: 5),
      httpClient: MockClient((_) => Completer<http.Response>().future),
    );
    await expectLater(
      timeoutService.sendMessage('Hello'),
      throwsA(isA<ChatApiException>()),
    );

    final connectionService = ChatApiService(
      getIdToken: () async => 'token',
      httpClient: MockClient(
        (_) async => throw http.ClientException('offline'),
      ),
    );
    await expectLater(
      connectionService.sendMessage('Hello'),
      throwsA(isA<ChatApiException>()),
    );
  });
}
