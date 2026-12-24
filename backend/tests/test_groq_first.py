import json
import sys
from pathlib import Path

import pytest
import requests

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import create_app
from chat_service import ChatError, GroqChatService
from conversation_service import ConversationService
from conversation_safety import unsupported_personal_claim
from financial_response_service import FinancialResponseService, render_natural
from financial_tool_selection import GroqFinancialSelector, validate_request_alignment
from test_conversation import Auth
from test_financial_response import fact


class Response:
    def __init__(self, content=None, calls=None, status=200, error=None):
        self.status_code = status
        self.body = {"choices": [{"message": {"content": content, "tool_calls": calls}}]}
        if error:
            self.body["error"] = {"code": error}

    def json(self):
        return self.body


class Http:
    def __init__(self, *responses):
        self.responses = list(responses)
        self.calls = []

    def post(self, *args, **kwargs):
        self.calls.append(kwargs["json"])
        response = self.responses.pop(0)
        if isinstance(response, Exception):
            raise response
        return response


def service(http, **kwargs):
    return ConversationService(GroqChatService(http_client=http, api_key="test"), **kwargs)


def call(name="get_category_spending", arguments=None):
    return [{"type": "function", "function": {"name": name, "arguments": json.dumps(
        arguments or {"period": "current_month", "category": "Food"})}}]


@pytest.mark.parametrize(("question", "answer"), [
    ("Hello!", "Hello! How can I help?"),
    ("I'm worried about my spending lately.", "Try tracking one expense category at a time."),
    ("What do you suggest?", "Start with two manageable changes."),
    ("Can you explain that more simply?", "Think of it as a plan for your money."),
    ("Thanks, that helps.", "You're welcome!"),
    ("What is the 50/30/20 budgeting rule?", "It suggests dividing a budget into 50%, 30%, and 20% for different needs."),
    ("Give me three simple savings tips.", "1. Plan purchases. 2. Compare prices. 3. Save regularly."),
    ("Let's talk about something else.", "Sure! What would you like to discuss?"),
    ("I don't want to reduce my food spending.", "That's understandable. We can explore other expenses."),
])
def test_general_conversation_uses_one_groq_call_and_accepts_numbers(question, answer):
    http = Http(Response(answer))
    result = service(http).reply({"message": question, "history": []}, uid="alice")
    assert result["mode"] == "conversation" and result["reply"] == answer
    assert len(http.calls) == 1 and http.calls[0]["tool_choice"] == "auto"


@pytest.mark.parametrize("answer", [
    "You spent PKR 25,000 on Food this month.",
    "Your savings increased by 35%.",
    "Your Food spending was higher than Travel.",
    "You are over budget.",
    "I've updated your budget.",
    "I transferred money.",
    "If you'd like, your spending is higher than last month.",
])
def test_unverified_personal_claims_are_rejected(answer):
    assert unsupported_personal_claim(answer)
    with pytest.raises(ChatError) as error:
        service(Http(Response(answer))).reply({"message": "How am I doing?", "history": []}, uid="alice")
    assert error.value.code == "UNVERIFIED_PERSONAL_CLAIM"


@pytest.mark.parametrize("answer", [
    "If you spent PKR 500 on lunch, the example total would change.",
    "For example, a budget of PKR 1,000 can be split into categories.",
    "You could review your spending one category at a time.",
    "Your budget is a plan for your money.",
    "Review where you've spent money to spot patterns.",
    "Check whether your spending is higher than your limit.",
])
def test_general_examples_and_suggestions_are_allowed(answer):
    assert not unsupported_personal_claim(answer)


def test_tool_selection_is_validated_and_scoped_to_authenticated_user():
    class Tools:
        def current_period(self):
            return "2026-12"

        def execute(self, uid, name, args):
            assert (uid, name, args["category"]) == ("alice", "get_category_spending", "Food")
            return [fact()]

    http = Http(Response(calls=call()), Response(
        "You spent {{F1.amount}} on {{F1.category}} in {{F1.period}}. "
        "You could review one category at a time."))
    result = service(http, tools=Tools()).reply(
        {"message": "How much did I spend on Food?", "history": []}, uid="alice")
    assert result["generation_status"] == "generated"
    assert "PKR 4,000.00" in result["reply"]
    assert "4000" not in json.dumps(http.calls[1])
    assert len(http.calls) == 2


@pytest.mark.parametrize("calls", [
    call("delete_all", {"period": "current_month"}),
    call(arguments={"period": "current_month", "category": "Food", "uid": "other"}),
    call(arguments={"period": "tomorrow", "category": "Food"}),
    call(arguments={"period": "current_month", "category": "Unknown"}),
    call() * 2,
])
def test_invalid_or_untrusted_tool_calls_are_rejected(calls):
    with pytest.raises(ChatError) as error:
        service(Http(Response(calls=calls))).reply({"message": "Check spending", "history": []}, uid="alice")
    assert error.value.code == "INVALID_TOOL_RESPONSE"


@pytest.mark.parametrize("text", [
    "You spent {{F99.amount}} on Food.",
    "You spent PKR 999 on {{F1.category}}. {{F1.amount}}",
    "You spent {{F1.amount}} on Travel.",
    "You spent {{F1.amount}} because you bought more Food.",
    "Your spending increased. {{F1.amount}}",
])
def test_unverified_references_and_claims_cannot_be_rendered(text):
    with pytest.raises(ValueError):
        render_natural(text, [fact()], "How much did I spend on Food?")


def test_budget_and_comparison_require_all_verified_values():
    budget = fact("budget_spent", "get_budget_status", "Food", 4000,
                  {"limit": 5000, "remaining": 1000, "overspent": 0})
    assert "PKR 1,000.00" in render_natural(
        "{{F1.category}}: {{F1.amount}} of {{F1.limit}}, leaving {{F1.remaining}}.",
        [budget], "How is my Food budget?")
    with pytest.raises(ValueError):
        render_natural("You spent {{F1.amount}}.", [budget], "How is my Food budget?")
    comparison = fact("spending_comparison", "compare_spending", "Food", 4000, {
        "comparison_period": "2026-11", "comparison_category": "Food",
        "comparison_amount": 3000, "difference": 1000})
    assert "higher" in render_natural(
        "{{F1.amount}} was {{F1.relation}} than {{F1.comparison_amount}} in {{F1.comparison_period}}.",
        [comparison], "Compare with last month")


@pytest.mark.parametrize(("response", "code", "status"), [
    (requests.Timeout(), "PROVIDER_TIMEOUT", 504),
    (requests.ConnectionError(), "PROVIDER_NETWORK", 502),
    (Response(status=429), "PROVIDER_RATE_LIMITED", 429),
    (Response(status=503), "PROVIDER_ERROR", 502),
    (Response(), "INVALID_PROVIDER_RESPONSE", 502),
])
def test_provider_failures_have_sanitized_request_ids(response, code, status):
    app = create_app(auth_service=Auth(), conversation_service=service(Http(response, response)))
    result = app.test_client().post("/api/v1/chat/conversation",
        json={"message": "Hello!", "history": []}, headers={"Authorization": "Bearer valid"})
    assert result.status_code == status and result.json["code"] == code
    assert len(result.headers["X-Request-ID"]) == 32


def test_native_tool_failure_has_only_one_structured_recovery():
    body = {"tool": None, "reply": "Try reviewing one expense at a time.", "period": None,
            "category": None, "comparison_period": None, "comparison_category": None}
    http = Http(Response(status=400, error="tool_use_failed"), Response(json.dumps(body)))
    decision = GroqFinancialSelector(http=http, key="test").interpret("Hello!", [], "2026-12")
    assert decision.reply == body["reply"] and len(http.calls) == 2
    assert "response_format" in http.calls[1]


@pytest.mark.parametrize(("question", "name", "args"), [
    ("How much did I spend on Food?", "get_category_spending",
     {"period": "current_month", "category": "Travel"}),
    ("How much did I spend on Food?", "get_spending_summary", {"period": "current_month"}),
    ("What did I spend last month?", "get_spending_summary", {"period": "current_month"}),
])
def test_explicit_category_and_period_mismatches_are_rejected(question, name, args):
    with pytest.raises(ValueError):
        validate_request_alignment(question, name, args, "2026-12")


def test_failed_financial_explanation_is_explicit_and_preserves_verified_facts():
    class Chat:
        def compose_financial(self, *args):
            raise ChatError("PROVIDER_TIMEOUT", "Unavailable", 504)

    reply, status = FinancialResponseService(Chat()).respond_with_status(
        "How much on Food?", [], [fact()])
    assert status == "fallback" and "PKR 4,000.00" in reply
