import 'package:ai_finance_app/services/chat_intent.dart';
import 'package:ai_finance_app/services/chat_conversation_context.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> intent(String operation, List<String> categories) => {
  'operation': operation,
  'categories': categories,
  'period': 'current_month',
  'references_context': false,
  'needs_clarification': false,
};

void main() {
  test('validates operations, categories, dates and fields', () {
    final valid = intent('category_comparison', ['Food', 'Travel']);
    expect(ChatIntent.parse(valid).categories, ['Food', 'Travel']);
    for (final bad in [
      {...valid, 'uid': 'x'},
      {...valid, 'operation': 'query'},
      {
        ...valid,
        'categories': ['Food', 'Unknown'],
      },
      {
        ...valid,
        'categories': ['Food', 'Food'],
      },
      {...valid, 'period': 'last_month'},
      {...valid, 'references_context': 1},
      {
        ...valid,
        'categories': ['Food'],
      },
    ]) {
      expect(() => ChatIntent.parse(bad), throwsFormatException);
    }
  });

  test(
    'simple questions stay local and natural variants use interpretation',
    () {
      expect(ChatIntent.isSimple('How much did I spend on food?'), isTrue);
      expect(
        ChatIntent.isSimple('Where did my money go on groceries?'),
        isFalse,
      );
      expect(
        ChatIntent.isSimple('How close am I to my savings goal?'),
        isFalse,
      );
    },
  );

  test('context contains only bounded routing metadata', () {
    final memory = ChatConversationContext();
    for (final question in [
      'How much did I spend on food?',
      'And on transport?',
    ]) {
      final result = memory.resolve(question);
      memory.remember(result);
      memory.rememberIntent(ChatIntent.fromLocal(result.question));
    }
    expect(memory.intentContextJson, {
      'operation': 'category_spending',
      'categories': ['Travel'],
      'period': 'current_month',
      'recent_categories': ['Travel', 'Food'],
    });
    memory.clear();
    expect(memory.intentContextJson, isNull);
  });
}
