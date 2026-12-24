import json
import sys
from pathlib import Path

import pytest
import requests

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import create_app, UserRateLimiter
from chat_intent_service import GroqIntentService, validate_context, validate_intent
from chat_service import ChatError, GroqChatService
from firebase_auth_service import FirebaseAuthError


def intent(operation="category_spending", categories=None, **kwargs):
    return {"operation": operation, "categories": ["Food"] if categories is None else categories,
            "period": "current_month", "references_context": False,
            "needs_clarification": False, **kwargs}


class Response:
    status_code = 200

    def __init__(self, content):
        self.content = content

    def json(self):
        return {"choices": [{"message": {"content": self.content}}]}


class Http:
    def __init__(self, content=None, error=None):
        self.content, self.error, self.calls = content, error, []

    def post(self, *args, **kwargs):
        self.calls.append(kwargs)
        if self.error:
            raise self.error
        return Response(self.content)


@pytest.mark.parametrize(("question", "result"), [
    ("Where did my money go for groceries?", intent()),
    ("And on travel?", intent(categories=["Travel"], references_context=True)),
    ("Which was higher?", intent("category_comparison", ["Food", "Travel"], references_context=True)),
    ("How am I doing against my limits?", intent("budget_status", [])),
    ("How close am I to my savings goal?", intent("savings_progress", [])),
    ("Explain emergency funds", intent("advice", [], period="unspecified")),
])
def test_structured_interpretation(question, result):
    http = Http(json.dumps(result))
    service = GroqIntentService(http_client=http, api_key="test", model="openai/gpt-oss-120b")
    context = ({"operation": "category_spending", "categories": ["Food"],
                "period": "current_month", "recent_categories": ["Food", "Travel"]}
               if result["references_context"] else None)
    assert service.interpret(question, context) == result
    body = http.calls[0]["json"]
    assert body["response_format"]["json_schema"]["strict"] is True
    assert body["model"] == "openai/gpt-oss-120b"
    assert json.loads(body["messages"][1]["content"]) == {"question": question, "context": context}


@pytest.mark.parametrize("bad", [
    intent(extra="unexpected"), intent(operation="database_query"),
    intent(categories=["Unknown"]), intent(categories=["Food", "Food"]),
    intent("category_comparison", ["Food"]), intent(period="last_month"),
    intent(references_context=1), intent(period="unsupported"),
    intent("clarification", []), intent("spending", ["Food"]),
    intent(categories=[{"amount": 100}]),
])
def test_invalid_intents_rejected(bad):
    with pytest.raises(ValueError):
        validate_intent(bad)


def test_context_minimization():
    context = {"operation": "category_spending", "categories": ["Travel"],
               "period": "current_month", "recent_categories": ["Travel", "Food"]}
    assert validate_context(context) == context
    with pytest.raises(ValueError):
        validate_context({**context, "uid": "private"})
    with pytest.raises(ValueError):
        validate_context({**context, "recent_categories": ["unknown"]})


def test_other_configured_models_use_validated_json_mode():
    http = Http(json.dumps(intent()))
    service = GroqIntentService(http_client=http, api_key="test", model="other-model")
    assert service.interpret("How much on food?") == intent()
    assert http.calls[0]["json"]["response_format"] == {"type": "json_object"}


def test_context_comparison_cannot_invent_previous_categories():
    http = Http(json.dumps(intent("category_comparison", ["Food", "Health"],
                                  references_context=True)))
    service = GroqIntentService(http_client=http, api_key="test")
    context = {"operation": "category_spending", "categories": ["Food"],
               "period": "current_month", "recent_categories": ["Food", "Travel"]}
    assert service.interpret("Which was higher?", context)["needs_clarification"]


@pytest.mark.parametrize(("http", "code"), [
    (Http("not json"), "INVALID_PROVIDER_RESPONSE"),
    (Http(json.dumps(intent(operation="bad"))), "INVALID_PROVIDER_RESPONSE"),
    (Http(error=requests.Timeout()), "PROVIDER_TIMEOUT"),
    (Http(error=requests.ConnectionError()), "PROVIDER_ERROR"),
])
def test_provider_failures(http, code):
    with pytest.raises(ChatError) as error:
        GroqIntentService(http_client=http, api_key="test").interpret("Where did my money go?")
    assert error.value.code == code


def test_unsupported_period_and_sensitive_input_do_not_reach_provider():
    http = Http()
    service = GroqIntentService(http_client=http, api_key="test")
    result = service.interpret("How much did I spend last year?")
    assert result["needs_clarification"] and result["period"] == "unsupported"
    with pytest.raises(ValueError):
        service.interpret("token=secret")
    assert not http.calls


def test_monthly_intents_use_explicit_reference_and_reject_future_dates():
    reference = "2026-01-10T12:00:00+05:00"
    historical = intent(period="2025-12", comparison_period=None)
    assert validate_intent(historical, reference) == historical
    comparison = intent("period_comparison", ["Food"], period="current_month",
                        comparison_period="previous_month")
    assert validate_intent(comparison, reference) == comparison
    for period in ("2026-02", "2024-12", "2025-13", "not-a-month"):
        with pytest.raises(ValueError):
            validate_intent(intent(period=period), reference)
    with pytest.raises(ValueError):
        validate_intent(historical)
    context = {"operation": "category_spending", "categories": ["Food"],
               "period": "2025-12", "recent_categories": ["Food"]}
    assert validate_context(context, reference) == context
    http = Http(json.dumps(historical))
    service = GroqIntentService(http_client=http, api_key="test")
    assert service.interpret("Food spending in December 2025", context, reference) == historical
    body = json.loads(http.calls[0]["json"]["messages"][1]["content"])
    assert body["reference_date"] == reference
    assert "2025" in body["question"]


@pytest.mark.parametrize(("operation", "categories"), [
    ("category_highest", []), ("budget_comparison", ["Food", "Travel"]),
    ("budget_utilization", []),
])
def test_new_operations_validate(operation, categories):
    assert validate_intent(intent(operation, categories))["operation"] == operation


class Auth:
    def verify_token(self, token):
        if token != "valid":
            raise FirebaseAuthError()
        return "test-user"


class IntentService:
    def interpret(self, message, context):
        return intent()


def test_endpoint_requires_auth_and_rate_limits():
    app = create_app(auth_service=Auth(), intent_service=IntentService(),
                     rate_limiter=UserRateLimiter(limit=1))
    client = app.test_client()
    url = "/api/v1/chat/intent"
    assert client.post(url, json={"message": "Food?"}).status_code == 401
    headers = {"Authorization": "Bearer valid"}
    assert client.post(url, json={"message": "Food?", "uid": "x"}, headers=headers).status_code == 400
    # A rejected authenticated request also consumes the shared chat rate limit.
    assert client.post(url, json={"message": "Food?"}, headers=headers).status_code == 429


def test_endpoint_returns_validated_intent():
    app = create_app(auth_service=Auth(), intent_service=IntentService())
    response = app.test_client().post("/api/v1/chat/intent", json={"message": "Food?"},
                                      headers={"Authorization": "Bearer valid"})
    assert response.status_code == 200
    assert response.get_json() == {"intent": intent()}


def test_numeric_protection_remains_in_chat_service():
    http = Http()
    http.post = lambda *a, **kw: Response("You spent 99999.")
    service = GroqChatService(http_client=http, api_key="test")
    summary = {"currency": "PKR", "period": "2026-11",
               "cash_flow": {"state": "available", "income": 100, "expenses": 20, "surplus": 80}}
    assert "exact figures" in service.reply("Explain my cash flow", summary=summary)
