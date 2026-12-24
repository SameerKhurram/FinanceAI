import 'package:ai_finance_app/services/chat_summary_router.dart';
import 'package:ai_finance_app/services/financial_summary_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('routes named spending categories and aliases without cash totals', () {
    for (final question in [
      'How much did I spend on food?',
      'What are my transport expenses?',
      'How much did I spend on groceries?',
    ]) {
      expect(ChatSummaryRouter.sectionsFor(question), {
        FinancialSummarySection.expensesByCategory,
      }, reason: question);
    }
    expect(ChatSummaryRouter.categoriesIn('food and transportation'), {'Food', 'Travel'});
    expect(ChatSummaryRouter.categoriesIn('seafood and foodstuff'), isEmpty);
    expect(ChatSummaryRouter.sectionsFor('How much food budget remains?'), {
      FinancialSummarySection.budgets,
    });
    expect(ChatSummaryRouter.sectionsFor('What is a food budget?'), isEmpty);
  });
  test('routes common topics to only their relevant sections', () {
    expect(ChatSummaryRouter.sectionsFor('How much did I spend this month?'), {
      FinancialSummarySection.cashFlow,
    });
    expect(
      ChatSummaryRouter.sectionsFor('What was my biggest expense category?'),
      {
        FinancialSummarySection.cashFlow,
        FinancialSummarySection.expensesByCategory,
      },
    );
    expect(ChatSummaryRouter.sectionsFor('Track my budget'), {
      FinancialSummarySection.budgets,
    });
    expect(ChatSummaryRouter.sectionsFor('Check my savings goal'), {
      FinancialSummarySection.savingsGoals,
    });
    expect(
      ChatSummaryRouter.sectionsFor('What is an emergency fund?'),
      isEmpty,
    );
  });

  test('selects multiple sections only when wording calls for them', () {
    expect(ChatSummaryRouter.sectionsFor('Can I afford it with my budget?'), {
      FinancialSummarySection.cashFlow,
      FinancialSummarySection.budgets,
    });
    expect(ChatSummaryRouter.sectionsFor('Analyze expenses'), {
      FinancialSummarySection.cashFlow,
      FinancialSummarySection.expensesByCategory,
    });
    expect(ChatSummaryRouter.sectionsFor('Tell me about my money'), isEmpty);
  });

  test('routes personal savings progress wording to savings goals', () {
    for (final question in [
      'How much do I still need to save?',
      'How much have I saved?',
      'How are my savings goals progressing?',
      'What is my remaining savings target?',
    ]) {
      expect(
        ChatSummaryRouter.sectionsFor(question),
        {FinancialSummarySection.savingsGoals},
        reason: question,
      );
    }
  });

  test('does not route general savings education to personal goal data', () {
    expect(ChatSummaryRouter.sectionsFor('What is a savings goal?'), isEmpty);
    expect(ChatSummaryRouter.sectionsFor('How much should I save for retirement?'), isEmpty);
  });
}
