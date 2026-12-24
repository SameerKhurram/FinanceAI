import json
import sys
from pathlib import Path

import pytest
import requests

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from chat_service import ChatError, GroqChatService
from conversation_service import ConversationService, has_recent_financial_context
from financial_response_service import FinancialResponseService, fact_context
from financial_tool_selection import ConversationDecision
from financial_tools import render_facts


def fact(metric="category_spending", operation="get_category_spending",
         category="Food", amount=4000, values=None, status="available", ref="F1"):
    return {"id": ref, "operation": operation, "metric": metric, "category": category,
            "period": "2026-12", "amount": amount, "currency": "PKR", "values": values or {},
            "status": status, "provenance": {"source": "authenticated_firestore",
                                               "calculation": "financeai_v1"}}


def ref(name="F1"):
    return {"kind": "fact", "ref": name, "text": None}


def guidance(text):
    return {"kind": "guidance", "ref": None, "text": text}


class Chat:
    def __init__(self, plan=None, error=None):
        self.plan, self.error, self.calls = plan, error, []
    def compose_financial(self, *args):
        self.calls.append(args)
        if self.error:
            raise self.error
        return self.plan


def test_natural_guidance_and_trusted_fact_rendering():
    facts = [fact()]
    chat = Chat({"parts": [ref(), guidance("You could review your Food purchases to see which costs could wait.")]})
    reply = FinancialResponseService(chat).respond("How can I improve my Food spending?", [], facts)
    assert "Food spending" in reply and "PKR 4,000.00" in reply
    assert reply.endswith("You could review your Food purchases to see which costs could wait.")
    assert "4000" not in json.dumps(chat.calls[0][2])
    assert "4000" not in json.dumps(chat.calls[0][2], ensure_ascii=False)


def test_fact_wording_slots_are_filled_only_from_verified_values():
    facts = [fact()]
    form = fact_context(facts)[0]["forms"][1]
    chat = Chat({"parts": [{"kind": "fact", "ref": "F1", "text": form}]})
    service = FinancialResponseService(chat)
    assert service.respond("Food spending?", [], facts) == "Your Food spending was PKR 4,000.00 in 2026-12."
    for altered in (form.replace("{category}", "Travel"),
                    form.replace("{period}", "2025-01"),
                    form.replace("{amount}", "PKR 999"),
                    form.replace("was", "increased because of")):
        chat.plan = {"parts": [{"kind": "fact", "ref": "F1", "text": altered}]}
        assert service.respond("Food spending?", [], facts) == render_facts(facts)


@pytest.mark.parametrize("part", [
    ref("F99"),
    guidance("You spent PKR 900 on Food."),
    guidance("You spent four thousand because you were stressed."),
    guidance("Your Travel spending was higher in 2025-10."),
    guidance("You could review your Travel purchases."),
    guidance("You could review your Food purchases because your budget is exceeded."),
    {"kind": "fact", "ref": "F1", "text": "Food was lower."},
    {"kind": "guidance", "ref": "F1", "text": "You could review spending."},
])
def test_unverified_claims_and_unknown_references_fall_back(part):
    facts = [fact()]
    chat = Chat({"parts": [ref(), part]})
    assert FinancialResponseService(chat).respond("Food spending?", [], facts) == render_facts(facts)


def test_comparison_direction_and_period_cannot_be_changed():
    facts = [fact("spending_comparison", "compare_spending", "Food", 4000,
                  {"comparison_period": "2026-11", "comparison_category": "Food",
                   "comparison_amount": 3000, "difference": 1000})]
    chat = Chat({"parts": [ref(), guidance("Consider reviewing your Food spending.")]})
    reply = FinancialResponseService(chat).respond("Why did Food spending increase?", [], facts)
    assert "2026-12" in reply and "2026-11" in reply
    assert "PKR 1,000.00 higher" in reply
    assert "don't establish the cause" in reply
    facts[0]["values"]["difference"] = -1000
    with pytest.raises(ChatError) as error:
        FinancialResponseService(chat).respond("Compare", [], facts)
    assert error.value.code == "INVALID_FINANCIAL_FACTS"


def test_budget_and_savings_guidance_use_only_relevant_objects():
    budget = [fact("budget_spent", "get_budget_status", "Food", 4000,
                   {"limit": 3000, "remaining": -1000, "overspent": 1000})]
    chat = Chat({"parts": [ref(), guidance("You might check your budget limits before setting your next limit.")]})
    reply = FinancialResponseService(chat).respond("Am I over budget?", [], budget)
    assert "over by PKR 1,000.00" in reply
    assert "You might check" in reply
    savings = [fact("savings_saved", "get_savings_progress", None, 350,
                    {"target": 1000, "remaining": 650, "goal_count": 1})]
    chat.plan = {"parts": [ref(), guidance("You could track your savings progress.")]}
    assert "PKR 650.00" in FinancialResponseService(chat).respond("Check savings", [], savings)


@pytest.mark.parametrize("code", ["PROVIDER_TIMEOUT", "PROVIDER_RATE_LIMITED", "PROVIDER_NETWORK",
                                  "INVALID_PROVIDER_RESPONSE"])
def test_generation_failure_falls_back_without_retry(code):
    facts = [fact()]
    chat = Chat(error=ChatError(code, "private details", 502))
    assert FinancialResponseService(chat).respond("Food spending?", [], facts) == render_facts(facts)
    assert len(chat.calls) == 1


def test_missing_partial_and_malformed_facts():
    chat = Chat()
    for status in ("no_records", "partial", "unavailable"):
        facts = [fact(amount=None, status=status)]
        result = FinancialResponseService(chat).respond("Food spending?", [], facts)
        assert "PKR" not in result
    assert not chat.calls
    invalid = fact(category="Unknown")
    with pytest.raises(ValueError):
        fact_context([invalid])
    invalid = fact()
    invalid["provenance"]["source"] = "client"
    with pytest.raises(ChatError):
        FinancialResponseService(chat).respond("Food spending?", [], [invalid])


def test_summary_requires_highest_or_breakdown_and_no_duplicate_refs():
    facts = [fact("spending_total", "get_spending_summary", None, 6000),
             fact("category_spending", "get_spending_summary", "Food", 4000, ref="F2"),
             fact("highest_spending", "get_spending_summary", "Food", 4000, ref="F3")]
    chat = Chat({"parts": [ref()]})
    assert FinancialResponseService(chat).respond("Where is most of my money going?", [], facts) == render_facts(facts)
    chat.plan = {"parts": [ref("F3")]}
    assert "highest-spending" in FinancialResponseService(chat).respond("Where is most of my money going?", [], facts)
    chat.plan = {"parts": [ref("F3"), ref("F3")]}
    assert FinancialResponseService(chat).respond("Where is most of my money going?", [], facts) == render_facts(facts)


def test_followups_requery_and_topic_switch_does_not_reuse_old_facts():
    history = [{"role": "user", "content": "Where is most of my money going?"},
               {"role": "assistant", "content": "I checked your Food spending in 2026-12."}]
    assert has_recent_financial_context(history)
    assert not has_recent_financial_context(history + [
        {"role": "user", "content": "Tell me something interesting."},
        {"role": "assistant", "content": "What would you like to hear?"}])
    assert not has_recent_financial_context([
        {"role": "user", "content": "I'm worried about money."},
        {"role": "assistant", "content": "That sounds difficult."}])

    class Selector:
        def __init__(self):
            self.calls = []
        def interpret(self, message, history, current):
            self.calls.append(message)
            return ConversationDecision(tool="get_category_spending",
                                        arguments={"category": "Food", "period": "previous_month"})
    class Tools:
        def current_period(self):
            return "2026-12"
        def execute(self, uid, name, args):
            assert uid == "alice" and args["period"] == "previous_month"
            return [dict(fact(), period="2026-11")]
    selector = Selector()
    chat = Chat({"parts": [ref()]})
    service = ConversationService(chat, selector=selector, tools=Tools())
    result = service.reply({"message": "What about last month?", "history": history}, uid="alice")
    assert selector.calls == ["What about last month?"]
    assert "2026-11" in result["reply"] and "2026-12" not in result["reply"]


def test_provider_request_uses_references_and_contains_no_amounts():
    class Response:
        status_code = 200
        def json(self):
            return {"choices": [{"message": {"content":
                "You spent {{F1.amount}} on {{F1.category}} in {{F1.period}}."}}]}
    class Http:
        def post(self, *args, **kwargs):
            self.body = kwargs["json"]
            return Response()
    http = Http()
    chat = GroqChatService(http_client=http, api_key="test", model="openai/gpt-oss-120b")
    reply = FinancialResponseService(chat).respond("How much did I spend on Food?", [], [fact()])
    assert "PKR 4,000.00" in reply
    assert "response_format" not in http.body
    assert "4000" not in json.dumps(http.body)
    assert "4,000" not in json.dumps(http.body)


@pytest.mark.parametrize("error", [requests.Timeout(), requests.ConnectionError()])
def test_actual_provider_transport_errors_use_fallback(error):
    class Http:
        def post(self, *args, **kwargs):
            raise error
    facts = [fact()]
    chat = GroqChatService(http_client=Http(), api_key="test")
    assert FinancialResponseService(chat).respond("Food spending?", [], facts) == render_facts(facts)
