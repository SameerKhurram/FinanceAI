import 'dart:convert';

import 'package:ai_finance_app/services/categorization_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'health stays public and category request carries Firebase token',
    () async {
      final requests = <http.Request>[];
      final client = HttpCategorizationClient(
        baseUrl: 'http://127.0.0.1:5000',
        idTokenProvider: () async => 'verified-test-token',
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/health') return http.Response('{}', 200);
          return http.Response(
            jsonEncode({
              'predicted_category': 'Food',
              'category': 'Food',
              'confidence': 0.9,
            }),
            200,
          );
        }),
      );

      expect(await client.isAvailable(), isTrue);
      final result = await client.suggestCategory(description: 'lunch');

      expect(result?.category, 'Food');
      expect(requests.first.headers.containsKey('Authorization'), isFalse);
      expect(
        requests.last.headers['Authorization'],
        'Bearer verified-test-token',
      );
    },
  );

  test('missing token skips protected categorization request', () async {
    var postCount = 0;
    final client = HttpCategorizationClient(
      baseUrl: 'http://127.0.0.1:5000',
      idTokenProvider: () async => null,
      httpClient: MockClient((request) async {
        postCount++;
        return http.Response('{}', 200);
      }),
    );

    expect(await client.suggestCategory(description: 'lunch'), isNull);
    expect(postCount, 0);
  });
}
