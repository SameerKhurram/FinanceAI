import 'dart:async';
import 'dart:convert';

import 'package:ai_finance_app/screens/ai_chat_screen.dart';
import 'package:ai_finance_app/services/chat_api_service.dart';
import 'package:ai_finance_app/services/chat_message_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response response(Map<String, Object?> body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

Map<String, Object?> fact({String category = 'Food'}) => {
  'id': 'F1',
  'operation': 'get_category_spending',
  'metric': 'category_spending',
  'period': '2026-12',
  'category': category,
  'amount': 4000,
  'currency': 'PKR',
  'status': 'available',
  'values': <String, Object?>{},
  'provenance': {
    'source': 'authenticated_firestore',
    'calculation': 'financeai_v1',
  },
};

Future<void> send(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.tap(find.byIcon(Icons.send));
  await tester.pump();
}

void main() {
  testWidgets(
    'unified authenticated chat handles facts, follow-ups and general chat',
    (tester) async {
      final requests = <http.Request>[];
      final memory = ChatMessageMemory();
      final service = ChatApiService(
        getIdToken: () async => 'test-token',
        baseUrl: 'http://127.0.0.1:5000',
        httpClient: MockClient((request) async {
          requests.add(request);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['message'] == 'How much did I spend on Food?') {
            return response({
              'status': 'ok',
              'mode': 'financial_facts',
              'reply': 'Food spending was PKR 4,000.',
              'facts': [fact()],
            });
          }
          return response({
            'status': 'ok',
            'mode': 'conversation',
            'reply': 'Here is some advice.',
          });
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AiChatScreen(chatService: service, messageMemory: memory),
        ),
      );
      await send(tester, 'How much did I spend on Food?');
      await tester.pumpAndSettle();
      expect(find.text('Food spending was PKR 4,000.'), findsOneWidget);
      await send(tester, 'And Travel?');
      await tester.pumpAndSettle();
      await send(tester, 'What is an emergency fund?');
      await tester.pumpAndSettle();
      expect(requests, hasLength(3));
      for (final request in requests) {
        expect(request.url.path, '/api/v1/chat/conversation');
        expect(request.headers['authorization'], 'Bearer test-token');
      }
      final history = jsonDecode(requests[1].body)['history'] as List;
      expect(history[0], {
        'role': 'user',
        'content': 'How much did I spend on Food?',
      });
      expect(history[1]['role'], 'assistant');
      expect(history[1]['content'], contains('Food'));
      expect(history[1]['content'], isNot(contains('4,000')));
      expect(memory.messages, hasLength(6));
    },
  );

  testWidgets(
    'loading prevents duplicate sends and retry does not duplicate turns',
    (tester) async {
      final pending = Completer<http.Response>();
      var calls = 0;
      final memory = ChatMessageMemory();
      final service = ChatApiService(
        getIdToken: () async => 'test-token',
        baseUrl: 'http://127.0.0.1:5000',
        httpClient: MockClient((_) async {
          calls++;
          if (calls == 1) return pending.future;
          return response({
            'status': 'ok',
            'mode': 'conversation',
            'reply': 'Hello back.',
          });
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AiChatScreen(chatService: service, messageMemory: memory),
        ),
      );
      await send(tester, 'Hello');
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.send))
            .onPressed,
        isNull,
      );
      expect(memory.messages, isEmpty);
      pending.complete(response({'message': 'private internal details'}, 504));
      await tester.pumpAndSettle();
      expect(find.textContaining('private internal details'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('Hello'), findsOneWidget);
      expect(find.text('Hello back.'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(memory.messages, hasLength(2));
    },
  );

  testWidgets('account switch discards an in-flight reply and clears memory', (
    tester,
  ) async {
    final accounts = StreamController<String?>.broadcast();
    final pending = Completer<http.Response>();
    final memory = ChatMessageMemory()..rememberExchange('Hello', 'Welcome');
    final service = ChatApiService(
      getIdToken: () async => 'test-token',
      baseUrl: 'http://127.0.0.1:5000',
      httpClient: MockClient((_) => pending.future),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AiChatScreen(
          chatService: service,
          accountChanges: accounts.stream,
          messageMemory: memory,
        ),
      ),
    );
    accounts.add('first');
    await tester.pump();
    await send(tester, 'How much did I spend?');
    accounts.add('second');
    await tester.pump();
    pending.complete(
      response({'status': 'ok', 'mode': 'conversation', 'reply': 'Old reply'}),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old reply'), findsNothing);
    expect(memory.messages, isEmpty);
    accounts.add(null);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await accounts.close();
  });

  testWidgets(
    'authentication failure has no retry and sensitive input is not sent',
    (tester) async {
      var calls = 0;
      final service = ChatApiService(
        getIdToken: () async => 'test-token',
        baseUrl: 'http://127.0.0.1:5000',
        httpClient: MockClient((_) async {
          calls++;
          return response({'message': 'secret details'}, 401);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(home: AiChatScreen(chatService: service)),
      );
      await send(tester, 'My password is secret');
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await send(tester, 'Hello');
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.textContaining('sign in again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.textContaining('secret details'), findsNothing);
    },
  );

  test(
    'invalid responses and unavailable backends never become answers',
    () async {
      for (final reply in [
        response({
          'status': 'ok',
          'mode': 'financial_facts',
          'reply': 'Unknown',
        }),
        response({
          'status': 'ok',
          'mode': 'conversation',
          'reply': '{"tool":"x"}',
        }),
        response({
          'status': 'ok',
          'mode': 'conversation',
          'reply': 'get_budget_status',
        }),
        response({
          'status': 'ok',
          'mode': 'financial_facts',
          'reply': 'Unknown',
          'facts': [
            fact()..['provenance'] = {'source': 'client'},
          ],
        }),
        http.Response('not json', 200),
        http.Response('<html>unavailable</html>', 503),
      ]) {
        final memory = ChatMessageMemory();
        final service = ChatApiService(
          getIdToken: () async => 'test-token',
          baseUrl: 'http://127.0.0.1:5000',
          httpClient: MockClient((_) async => reply),
        );
        await expectLater(
          service.converseWithMemory('Hello', memory),
          throwsA(isA<ChatApiException>()),
        );
        expect(memory.messages, isEmpty);
      }
    },
  );
}
