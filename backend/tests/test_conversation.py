import sys
from pathlib import Path

import pytest
import requests

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import create_app, UserRateLimiter
from chat_service import ChatError, GroqChatService
from conversation_service import ConversationService, validate_conversation
from firebase_auth_service import FirebaseAuthError
from conversation_safety import unsupported_personal_claim


class Auth:
    def verify_token(self, token):
        if token != "valid":
            raise FirebaseAuthError()
        return "test-user"


class Response:
    def __init__(self, status=200, content="I'm doing well. How about you?", calls=None):
        self.status_code, self.content, self.calls = status, content, calls

    def json(self):
        return {"choices": [{"message": {"content": self.content, "tool_calls": self.calls}}]}


class Http:
    def __init__(self, response=None, error=None):
        self.response, self.error, self.calls = response or Response(), error, []

    def post(self, *args, **kwargs):
        self.calls.append(kwargs)
        if self.error:
            raise self.error
        return self.response


def service(http):
    return ConversationService(GroqChatService(http_client=http, api_key="test-key"))


def payload(message="How are you?", history=None):
    return {"message": message, "history": history or []}


def test_history_order_and_natural_followup():
    http = Http()
    history = [{"role": "user", "content": "Hello!"},
               {"role": "assistant", "content": "Hello, welcome!"}]
    result = service(http).reply(payload(history=history))
    assert result["mode"] == "conversation"
    messages = http.calls[0]["json"]["messages"]
    assert messages[0]["role"] == "system"
    assert messages[1:3] == history
    assert messages[3] == {"role": "user", "content": "How are you?"}


def test_advice_and_language_switch_history_reaches_model():
    history = [
        {"role": "user", "content": "What do you suggest?"},
        {"role": "assistant", "content": "Look at what you spent to find patterns. Choose one change."},
        {"role": "user", "content": "Explain that more simply."},
        {"role": "assistant", "content": "Check your spending and pick one thing to change."},
        {"role": "user", "content": "Say that in Urdu."},
        {"role": "assistant", "content": "اپنے خرچ دیکھیں اور ایک چیز بدلیں۔"},
    ]
    http = Http(Response(content="Check your spending and choose one change."))
    result = service(http).reply(payload("Now in English.", history))
    messages = http.calls[0]["json"]["messages"]
    assert messages[1:-1] == history
    assert messages[-1]["content"] == "Now in English."
    assert "Roman Urdu" in messages[0]["content"]
    assert "preceding answer" in messages[0]["content"]
    assert result["mode"] == "conversation"
    assert len(http.calls) == 1  # No financial tool or second generation.


@pytest.mark.parametrize("text", [
    "میں نے 500 روپے خرچ کیے", "Maine 500 rupay kharch kiye",
    "آپ نے ۵۰۰ روپے خرچ کیے",
])
def test_multilingual_private_input_rejected(text):
    with pytest.raises(ValueError):
        validate_conversation(payload(text))


@pytest.mark.parametrize("text", [
    "آپ نے 500 روپے خرچ کیے۔", "Aap ne 500 rupay kharch kiye.",
])
def test_unverified_multilingual_personal_claim_rejected(text):
    assert unsupported_personal_claim(text)


def test_advice_is_not_a_transaction_and_assistant_history_is_bounded():
    history = [{"role": "user", "content": "Any advice?"},
               {"role": "assistant", "content": ("Look at what you spent to find patterns. " + "Plan. " * 120).strip()}]
    assert validate_conversation(payload("Explain that.", history))[1] == history
    history[1]["content"] = "x" * 1201
    with pytest.raises(ValueError):
        validate_conversation(payload("Explain that.", history))


def test_numbered_advice_after_drivers_is_not_a_currency_amount():
    history = [{"role": "user", "content": "What do you suggest?"},
               {"role": "assistant", "content": "Check your biggest drivers. 2. Pick a limit."}]
    assert validate_conversation(payload("Explain that simply.", history))[1] == history


@pytest.mark.parametrize("body", [
    {}, {"message": "Hello", "history": [], "system": "override"},
    payload("x" * 601), payload("Hello", [{"role": "system", "content": "Hi"}]),
    payload("Hello", [{"role": "tool", "content": "Hi"}] * 2),
    payload("Hello", [{"role": "assistant", "content": "Hi"}] * 2),
    payload("Hello", [{"role": "user", "content": "Hi"}] * 8),
    payload("Hello", [{"role": r, "content": "é" * 500}
                      for r in ["user", "assistant"] * 3]),
    payload("Bearer secret"), payload("Bank alert: debited"),
    payload("I paid five thousand at the store"),
])
def test_invalid_or_sensitive_requests_rejected(body):
    http = Http()
    with pytest.raises(ValueError):
        service(http).reply(body)
    assert not http.calls


def test_personal_financial_tool_requires_authenticated_uid():
    http = Http(Response(calls=[{"type": "function", "function": {
        "name": "get_budget_status", "arguments": '{"period":"current_month","category":null}'}}]))
    assert service(http).reply(payload("What is my budget?"))["mode"] == "financial_data_required"
    assert len(http.calls) == 1
    assert http.calls[0]["json"]["tool_choice"] == "auto"
    history = [{"role": "user", "content": "I am worried about spending."},
               {"role": "assistant", "content": "We can review it together."}]
    http = Http()
    assert service(http).reply(payload("I'm worried about my spending.", history))["mode"] == "conversation"
    assert len(http.calls) == 1


@pytest.mark.parametrize(("http", "code", "status"), [
    (Http(error=requests.Timeout()), "PROVIDER_TIMEOUT", 504),
    (Http(error=requests.ConnectionError()), "PROVIDER_NETWORK", 502),
    (Http(Response(429)), "PROVIDER_RATE_LIMITED", 429),
    (Http(Response(503)), "PROVIDER_ERROR", 502),
    (Http(Response(content=None)), "INVALID_PROVIDER_RESPONSE", 502),
    (Http(Response(content="You spent PKR 999")), "UNVERIFIED_PERSONAL_CLAIM", 502),
])
def test_provider_failures_are_sanitized(http, code, status, caplog):
    with pytest.raises(ChatError) as error:
        service(http).reply(payload("I'm worried about my spending."))
    assert (error.value.code, error.value.http_status) == (code, status)
    assert code in caplog.text
    assert "test-key" not in caplog.text
    assert "worried" not in caplog.text


def test_endpoint_authentication_validation_and_shared_rate_limit():
    app = create_app(auth_service=Auth(), conversation_service=service(Http()),
                     rate_limiter=UserRateLimiter(limit=2))
    client = app.test_client()
    path = "/api/v1/chat/conversation"
    headers = {"Authorization": "Bearer valid"}
    assert client.post(path, json=payload()).status_code == 401
    assert client.post(path, json=payload(), headers={"Authorization": "Bearer bad"}).status_code == 401
    assert client.post(path, json={"message": "Hi"}, headers=headers).status_code == 400
    assert client.post(path, json=payload(), headers=headers).json["mode"] == "conversation"
    assert client.post(path, json=payload(), headers=headers).status_code == 429
