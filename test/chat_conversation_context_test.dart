import 'package:ai_finance_app/services/chat_conversation_context.dart';
import 'package:ai_finance_app/services/chat_summary_router.dart';
import 'package:ai_finance_app/services/financial_summary_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;
  late ChatConversationContext memory;
  setUp(() {
    now = DateTime(2026, 11, 10, 12);
    memory = ChatConversationContext(now: () => now);
  });

  ConversationResolution ask(String question) {
    final result = memory.resolve(question);
    if (result.action == ConversationAction.send) memory.remember(result);
    return result;
  }

  test(
    'category follow-ups, corrections and switching use the prior operation',
    () {
      ask('How much did I spend on food?');
      expect(
        ask('And on transport?').question,
        'How much did I spend on Travel this month?',
      );
      expect(ask('What about groceries?').categories, ['Food']);
      expect(ask('I meant food').topic, FinancialQuestionTopic.spending);
      expect(memory.turns.length, 3);
      expect(memory.turns.last.period, 'current_month');
      ask('How is my budget doing?');
      expect(
        ask('What about transport?').question,
        'How much of my Travel budget remains this month?',
      );
      expect(memory.turns.length, 2);
    },
  );

  test('unrelated topics, expiration and explicit reset remove context', () {
    ask('How much did I spend on food?');
    ask('What is an emergency fund?');
    expect(ask('I meant food').action, ConversationAction.clarify);
    ask('How much did I spend on food?');
    now = now.add(const Duration(minutes: 15));
    expect(ask('And on transport?').action, ConversationAction.clarify);
    expect(memory.turns, isEmpty);
    ask('How much did I spend on food?');
    memory.clear();
    expect(ask('What about food?').action, ConversationAction.clarify);
    expect(
      ChatConversationContext().resolve('What about food?').action,
      ConversationAction.clarify,
    );
  });

  test(
    'ambiguous references and unsupported periods ask for clarification',
    () {
      ask('How much did I spend on food?');
      expect(
        ask('Which category was higher?').action,
        ConversationAction.clarify,
      );
      expect(
        ask('What about food and travel?').action,
        ConversationAction.clarify,
      );
      expect(
        ask('How much did I spend last month?').action,
        ConversationAction.clarify,
      );
      expect(memory.turns, isEmpty);
    },
  );

  test('corrections replace mistaken categories for comparisons', () {
    ask('How much did I spend on food?');
    ask('I meant travel');
    expect(
      ask('Which category was higher?').action,
      ConversationAction.clarify,
    );
    expect(
      ask('How much did I spend today?').action,
      ConversationAction.clarify,
    );
  });

  test('comparison uses only validated current-month aggregates', () {
    ask('How much did I spend on food?');
    ask('And on transport?');
    final result = memory.resolve('Which category was higher?');
    expect(result.action, ConversationAction.compare);
    expect(result.categories, ['Travel', 'Food']);
    const summary = FinancialSummary(
      period: '2026-11',
      expensesByCategory: CategoryExpenseSummary(
        state: SummaryDataState.available,
        items: [
          CategoryExpense(category: 'Food', amount: 1200),
          CategoryExpense(category: 'Travel', amount: 500),
        ],
      ),
    );
    expect(
      ChatConversationContext.comparisonAnswer(result.categories, summary),
      contains('Food was higher'),
    );
    expect(
      ChatConversationContext.comparisonAnswer(
        result.categories,
        const FinancialSummary(
          period: '2026-11',
          expensesByCategory: CategoryExpenseSummary.unavailable(),
        ),
      ),
      contains('unavailable'),
    );
    expect(
      ChatConversationContext.comparisonAnswer(['Food', 'Health'], summary),
      contains('do not have a reliable'),
    );
  });
}
