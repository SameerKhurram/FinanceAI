import 'package:ai_finance_app/services/chat_intent.dart';
import 'package:ai_finance_app/services/financial_explanation_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 1, 10, 12);
  const food = ChatIntent('category_spending', ['Food'], '2025-12');

  test('contextual explanations retain the selected month and category', () {
    final why = FinancialExplanationPlan.fromQuestion(
      'Why was it higher?',
      now,
      food,
    )!;
    expect(why.mode, 'change');
    expect(why.category, 'Food');
    expect(why.month!.key, '2025-12');
    expect(why.comparison!.key, '2025-11');
    final reduce = FinancialExplanationPlan.fromQuestion(
      'How can I reduce it?',
      now,
      food,
    )!;
    expect(reduce.mode, 'reduce');
    expect(reduce.category, 'Food');
    expect(
      FinancialExplanationPlan.fromQuestion(
        'How can I reduce it?',
        now,
        null,
      )!.needsClarification,
      isTrue,
    );
  });

  test(
    'explicit advice selects only relevant data and avoids stale context',
    () {
      expect(
        FinancialExplanationPlan.fromQuestion(
          'Which category should I focus on?',
          now,
          food,
        )!.category,
        isNull,
      );
      final budget = FinancialExplanationPlan.fromQuestion(
        'How can I improve my Food budget?',
        now,
        food,
      )!;
      expect(budget.mode, 'budget');
      expect(budget.category, 'Food');
      expect(budget.month!.key, '2026-01');
      final save = FinancialExplanationPlan.fromQuestion(
        'How can I save more money?',
        now,
        food,
      )!;
      expect(save.mode, 'save');
      expect(save.category, isNull);
      expect(
        FinancialExplanationPlan.fromQuestion(
          'Explain my financial situation',
          now,
          null,
        )!.mode,
        'situation',
      );
    },
  );

  test(
    'explicit periods are bounded and exact questions remain deterministic',
    () {
      final plan = FinancialExplanationPlan.fromQuestion(
        'Why did spending increase last month?',
        now,
        null,
      )!;
      expect(plan.month!.key, '2025-12');
      expect(plan.comparison!.key, '2025-11');
      expect(
        FinancialExplanationPlan.fromQuestion(
          'Why did spending increase in March 2027?',
          now,
          null,
        )!.needsClarification,
        isTrue,
      );
      expect(
        FinancialExplanationPlan.fromQuestion(
          'How much did I spend on Food?',
          now,
          null,
        ),
        isNull,
      );
      expect(
        FinancialExplanationPlan.fromQuestion(
          'What is an emergency fund?',
          now,
          null,
        ),
        isNull,
      );
    },
  );
}
