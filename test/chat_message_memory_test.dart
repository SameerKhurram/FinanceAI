import 'dart:async';
import 'dart:convert';

import 'package:ai_finance_app/services/chat_api_service.dart';
import 'package:ai_finance_app/services/chat_message_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('keeps educational numbers and normalized recent replies', () {
    final memory = ChatMessageMemory();
    expect(
      ChatMessageMemory.isSafeText('What is the 50/30/20 budgeting rule?'),
      isTrue,
    );
    expect(
      ChatMessageMemory.isSafeText('Give me three simple savings tips.'),
      isTrue,
    );
    memory.rememberExchange(
      'What is the 50/30/20 budgeting rule?',
      '1. Plan your needs.\n2. Consider wants.\n3. Save regularly.',
    );
    expect(memory.messages, hasLength(2));
    expect(memory.messages.last.content, isNot(contains('\n')));
    expect(ChatMessageMemory.isSafeText('I spent PKR 500 at a shop'), isFalse);
  });
  test('keeps ordered recent exchanges and expires after inactivity', () {
    var now = DateTime(2026, 12, 22);
    final memory = ChatMessageMemory(now: () => now);
    for (final word in ['Hello', 'Welcome', 'Thanks', 'Goodbye']) {
      memory.rememberExchange(word, 'Reply to $word');
    }
    expect(memory.messages.length, 6);
    expect(memory.messages.first.content, 'Welcome');
    expect(memory.messages.map((m) => m.role), [
      'user',
      'assistant',
      'user',
      'assistant',
      'user',
      'assistant',
    ]);
    now = now.add(const Duration(minutes: 15));
    expect(memory.messages, isEmpty);
    memory.rememberExchange('Hello again', 'Welcome back');
    expect(ChatMessageMemory().messages, isEmpty); // A new app session.
  });

  test('sensitive text and oversized history are not retained', () {
    final memory = ChatMessageMemory();
    memory.rememberExchange('Hello', 'Welcome');
    memory.rememberExchange('Bearer secret', 'Welcome');
    expect(memory.messages, isEmpty);
    memory.rememberExchange('I paid five thousand at the store', 'Okay');
    expect(memory.messages, isEmpty);
    for (var i = 0; i < 3; i++) {
      memory.rememberExchange('é' * 500, 'é' * 500);
    }
    expect(memory.messages.length, 4);
  });

  test(
    'keeps ordinary advice and language switches in chronological order',
    () {
      final memory = ChatMessageMemory()
        ..rememberExchange(
          'What do you suggest?',
          'Look at what you spent to find patterns. Plan one change.',
        )
        ..rememberExchange(
          'Explain that more simply.',
          'Check your spending and pick one thing to change.',
        )
        ..rememberExchange(
          'Say that in Urdu.',
          'اپنے خرچ دیکھیں اور ایک چیز بدلیں۔',
        );
      expect(memory.messages.map((m) => m.role), [
        'user',
        'assistant',
        'user',
        'assistant',
        'user',
        'assistant',
      ]);
      expect(memory.messages[1].content, contains('spent to find patterns'));
      expect(memory.messages.last.content, contains('اپنے خرچ'));
      expect(ChatMessageMemory.isSafeText('I paid at a shop'), isFalse);
    },
  );

  test('bounds long assistant history at a sentence boundary', () {
    final memory = ChatMessageMemory();
    final reply = 'First useful sentence. ${'More detail. ' * 150}';
    memory.rememberExchange('Tell me more.', reply);
    expect(
      memory.messages.last.content.length,
      lessThanOrEqualTo(ChatMessageMemory.maxAssistantLength),
    );
    expect(memory.messages.last.content, endsWith('.'));
  });

  test('keeps Urdu advice without retaining example amounts', () {
    final memory = ChatMessageMemory()
      ..rememberExchange(
        'Say that in Urdu.',
        'مثلاً 15,000 روپے کی حد رکھیں اور اپنے خرچ دیکھیں۔',
      );
    expect(memory.messages, hasLength(2));
    expect(memory.messages.last.content, contains('[amount omitted]'));
    expect(memory.messages.last.content, isNot(contains('15,000')));
  });

  test('failed request does not add history and retry adds it once', () async {
    final memory = ChatMessageMemory()..rememberExchange('Hello', 'Welcome');
    var attempts = 0;
    final service = ChatApiService(
      getIdToken: () async => 'test-token',
      baseUrl: 'http://127.0.0.1:5000',
      httpClient: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect((body['history'] as List).length, 2);
        attempts++;
        return attempts == 1
            ? http.Response('{}', 502)
            : http.Response(
                jsonEncode({
                  'status': 'ok',
                  'mode': 'conversation',
                  'reply': 'Try a spending plan.',
                }),
                200,
              );
      }),
    );
    await expectLater(
      service.converseWithMemory('What do you suggest?', memory),
      throwsA(isA<ChatApiException>()),
    );
    expect(memory.messages.length, 2);
    await service.converseWithMemory('What do you suggest?', memory);
    expect(memory.messages.length, 4);
  });

  test(
    'financial facts are parsed and only a reference is remembered',
    () async {
      final memory = ChatMessageMemory();
      final service = ChatApiService(
        getIdToken: () async => 'test-token',
        baseUrl: 'http://127.0.0.1:5000',
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'status': 'ok',
              'mode': 'financial_facts',
              'reply': 'Food spending was PKR 400.00.',
              'facts': [
                {
                  'id': 'F1',
                  'operation': 'get_category_spending',
                  'metric': 'category_spending',
                  'period': '2026-12',
                  'category': 'Food',
                  'amount': 400,
                  'currency': 'PKR',
                  'status': 'available',
                  'values': {},
                  'provenance': {
                    'source': 'authenticated_firestore',
                    'calculation': 'financeai_v1',
                  },
                },
              ],
            }),
            200,
          ),
        ),
      );
      final reply = await service.converseWithMemory(
        'How much did I spend on Food in 2026-12?',
        memory,
      );
      expect(reply.facts.single.amount, 400);
      expect(memory.messages.last.content, isNot(contains('400')));
      expect(memory.messages.last.content, contains('spending'));
    },
  );

  test('summary memory retains topic and period without amounts', () async {
    final memory = ChatMessageMemory();
    final service = ChatApiService(
      getIdToken: () async => 'test-token',
      baseUrl: 'http://127.0.0.1:5000',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'status': 'ok',
            'mode': 'financial_facts',
            'reply': 'Food was highest at PKR 4,000.',
            'facts': [
              {
                'id': 'F1',
                'operation': 'get_spending_summary',
                'metric': 'highest_spending',
                'period': '2026-12',
                'category': 'Food',
                'amount': 4000,
                'currency': 'PKR',
                'status': 'available',
                'values': {},
                'provenance': {
                  'source': 'authenticated_firestore',
                  'calculation': 'financeai_v1',
                },
              },
            ],
          }),
          200,
        ),
      ),
    );
    await service.converseWithMemory(
      'Where is most of my money going?',
      memory,
    );
    expect(memory.messages.last.content, contains('Food'));
    expect(memory.messages.last.content, contains('2026-12'));
    expect(memory.messages.last.content, isNot(contains('4,000')));
  });

  test(
    'conversation client sends bounded history and does not restore cleared memory',
    () async {
      final memory = ChatMessageMemory()..rememberExchange('Hello', 'Welcome');
      final pending = Completer<http.Response>();
      final service = ChatApiService(
        getIdToken: () async => 'test-token',
        baseUrl: 'http://127.0.0.1:5000',
        httpClient: MockClient((request) async {
          expect(request.url.path, '/api/v1/chat/conversation');
          expect(request.headers['authorization'], 'Bearer test-token');
          expect(jsonDecode(request.body), {
            'message': 'How are you?',
            'history': [
              {'role': 'user', 'content': 'Hello'},
              {'role': 'assistant', 'content': 'Welcome'},
            ],
          });
          return pending.future;
        }),
      );
      final result = service.converseWithMemory('How are you?', memory);
      memory.clear();
      pending.complete(
        http.Response(
          jsonEncode({
            'status': 'ok',
            'mode': 'conversation',
            'reply': 'Doing well.',
          }),
          200,
        ),
      );
      expect((await result).reply, 'Doing well.');
      expect(memory.messages, isEmpty);
    },
  );
}
