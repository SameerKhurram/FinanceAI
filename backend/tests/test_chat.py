"""Focused tests for the authenticated general-purpose chat endpoint."""

import sys
from pathlib import Path

import pytest
import requests

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import UserRateLimiter, create_app
from chat_service import ChatError, GroqChatService
from firebase_auth_service import FirebaseAuthError, FirebaseAuthService


class FakeAuth:
    def __init__(self, uid="test-user", error=None):
        self.uid = uid
        self.error = error
        self.tokens = []

    def verify_token(self, token):
        self.tokens.append(token)
        if self.error:
            raise self.error
        return self.uid


class FakeChat:
    def __init__(self, reply="A useful answer.", error=None):
        self.value = reply
        self.error = error
        self.messages = []
        self.summaries = []

    def reply(self, message, *, summary=None):
        self.messages.append(message)
        self.summaries.append(summary)
        if self.error:
            raise self.error
        return self.value


@pytest.fixture
def setup_client():
    auth, chat = FakeAuth(), FakeChat()
    app = create_app(auth_service=auth, chat_service=chat)
    app.config["TESTING"] = True
    return app.test_client(), auth, chat


def post(client, body=None, headers=None, raw=None):
    if headers is None:
        headers = {"Authorization": "Bearer valid-token"}
    if raw is not None:
        return client.post("/api/v1/chat", data=raw, headers=headers, content_type="application/json")
    return client.post("/api/v1/chat", json=body, headers=headers)


def test_valid_authenticated_request_returns_ai_reply(setup_client):
    client, auth, chat = setup_client
    response = post(client, {"message": "What is an emergency fund?"})
    assert response.status_code == 200
    assert response.get_json() == {"reply": "A useful answer."}
    assert auth.tokens == ["valid-token"]
    assert chat.messages == ["What is an emergency fund?"]
    assert chat.summaries == [None]


def test_valid_cash_flow_summary_reaches_chat_service(setup_client):
    client, _, chat = setup_client
    summary = {"currency": "PKR", "period": "2026-11", "cash_flow": {
        "state": "available", "income": 100000, "expenses": 25000, "surplus": 75000}}
    response = post(client, {"message": "How much did I spend this month?", "summary": summary})
    assert response.status_code == 200
    assert chat.summaries == [{"currency": "PKR", "period": "2026-11", "cash_flow": {
        "state": "available", "income": 100000.0, "expenses": 25000.0, "surplus": 75000.0}}]


def _goal_summary(state="available", items=None):
    return {"currency": "PKR", "period": "2026-11", "savings_goals": {
        "state": state, "items": items or []}}


def _goal(target, saved, remaining, status="active"):
    return {"state": "available", "target": target, "saved": saved,
            "remaining": remaining, "progress": min(saved / target, 1),
            "goal_status": status}


def _budget_summary(state="available", items=None):
    return {"currency": "PKR", "period": "2026-11", "budgets": {
        "state": state, "items": items or []}}


def _budget(category, limit, spent, status):
    return {"category": category, "limit": limit, "spent": spent,
            "remaining_budget": limit - spent, "status": status}


def test_category_spending_precedes_cash_total():
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = {"currency": "PKR", "period": "2026-11",
               "cash_flow": {"state": "available", "income": 20000, "expenses": 10000, "surplus": 10000},
               "expenses_by_category": {"state": "available", "items": [
                   {"category": "Food", "amount": 1200}, {"category": "Travel", "amount": 800}]}}
    assert "PKR 1,200 on Food" in service.reply("How much did I spend on food?", summary=summary)
    assert "PKR 800 on Travel" in service.reply("What are my transport expenses?", summary=summary)
    assert "PKR 10,000" in service.reply("How much did I spend this month?", summary=summary)
    assert "Food: PKR 1,200" in service.reply("Show my spending by category", summary=summary)
    assert service._http.kwargs is None


@pytest.mark.parametrize(("section", "expected"), [
    (None, "currently unavailable"),
    ({"state": "unavailable", "items": []}, "currently unavailable"),
    ({"state": "noRecords", "items": []}, "No Food expenses"),
])
def test_category_missing_or_unavailable_never_uses_total(section, expected):
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = {"currency": "PKR", "period": "2026-11",
               "cash_flow": {"state": "available", "income": 20000, "expenses": 10000, "surplus": 10000}}
    if section is not None:
        summary["expenses_by_category"] = section
    assert expected in service.reply("How much did I spend on food?", summary=summary)


def test_track_and_category_budget_with_overspending():
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = _budget_summary("available", [
        _budget("Food", 5000, 6500, "exceeded"), _budget("Bills", 10000, 1200, "onTrack")])
    assert "remaining budget is PKR 7,300" in service.reply("Track my budget and tell me", summary=summary)
    assert "remaining budget is PKR -1,500" in service.reply("How much food budget remains?", summary=summary)
    assert "For Food" in service.reply("Am I over budget for food?", summary=summary)
    assert "over the limit by PKR 1,500" in service.reply("Am I over budget for food?", summary=summary)
    assert "Categories over budget include Food" in service.reply("Am I over budget?", summary=summary)
    assert "No monthly budget is recorded for Travel" in service.reply("How much travel budget remains?", summary=summary)
    assert service._http.kwargs is None


def test_single_budget_question_remains_deterministic():
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = _budget_summary("available", [_budget("Food", 50000, 10000, "onTrack")])
    answer = service.reply("How much budget do I have remaining this month?", summary=summary)
    assert answer == (
        "For Food, the budget limit is PKR 50,000, spending is PKR 10,000, "
        "and the remaining budget is PKR 40,000. Remaining budget is not available cash."
    )
    assert service._http.kwargs is None


def test_multiple_budgets_sum_allocated_spent_and_signed_remaining():
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = _budget_summary("available", [
        _budget("Food", 5000, 6500, "exceeded"),
        _budget("Bills", 10000, 12000, "exceeded"),
    ])
    answer = service.reply("How much budget do I have remaining this month?", summary=summary)
    assert "2 monthly category budgets" in answer
    assert "total allocated budget is PKR 15,000" in answer
    assert "budgeted spending is PKR 18,500" in answer
    assert "remaining budget is PKR -3,500" in answer
    assert "not available cash" in answer
    assert service._http.kwargs is None


@pytest.mark.parametrize(("state", "expected"), [
    ("noRecords", "No monthly budgets are recorded for this period."),
    ("unavailable", "Your budget information is currently unavailable."),
])
def test_budget_empty_and_unavailable_states_are_explicit(state, expected):
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    assert service.reply("How much budget remains?", summary=_budget_summary(state)) == expected


def test_partial_budget_summary_is_rejected_by_existing_schema(setup_client):
    client, _, chat = setup_client
    summary = _budget_summary("partial", [_budget("Food", 5000, 1000, "onTrack")])
    response = post(client, {"message": "How much budget remains?", "summary": summary})
    assert response.status_code == 400
    assert response.get_json()["code"] == "INVALID_SUMMARY"
    assert chat.messages == []


def test_general_budget_advice_still_uses_groq():
    http = FakeHttp(FakeResponse(body={"choices": [{"message": {
        "content": "Review your regular costs and choose a realistic limit."}}]}))
    service = GroqChatService(http_client=http, api_key="test")
    summary = _budget_summary("available", [_budget("Food", 5000, 1000, "onTrack")])
    answer = service.reply("How can I manage my budget better?", summary=summary)
    assert answer == "Review your regular costs and choose a realistic limit."
    assert http.kwargs is not None


def test_multiple_savings_goals_get_exact_deterministic_aggregate():
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = _goal_summary("available", [
        _goal(200000, 25000, 175000, "active"),
        _goal(200000, 20000, 180000, "overdue"),
        _goal(200000, 15000, 185000, "active"),
        _goal(200000, 15000, 185000, "completed"),
    ])
    answer = service.reply("How are my savings goals progressing?", summary=summary)
    assert "PKR 75,000 toward a total target of PKR 800,000" in answer
    assert "Overall progress is 9.4%, with PKR 725,000 remaining." in answer
    assert "2 are active and 1 are overdue." in answer
    assert service._http.kwargs is None


@pytest.mark.parametrize("question", [
    "How much do I still need to save?",
    "How much have I saved?",
    "How are my savings goals progressing?",
    "What is my remaining savings target?",
])
def test_supported_savings_questions_use_deterministic_summary(question):
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = _goal_summary("available", [_goal(10000, 2500, 7500)])
    answer = service.reply(question, summary=summary)
    assert "PKR 2,500 toward a total target of PKR 10,000" in answer
    assert "PKR 7,500 remaining" in answer
    assert service._http.kwargs is None


def test_savings_goals_partial_data_is_scoped_to_available_goals():
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = _goal_summary("partial", [
        _goal(100000, 20000, 80000),
        {"state": "unavailable", "target": 200000, "saved": None,
         "remaining": None, "progress": None, "goal_status": None},
    ])
    answer = service.reply("How much have I saved toward my goals?", summary=summary)
    assert "For the 1 goal with available information" in answer
    assert "PKR 20,000 toward a total target of PKR 100,000" in answer
    assert "only the available goal information" in answer
    assert "PKR 300,000" not in answer


@pytest.mark.parametrize(("state", "expected"), [
    ("noRecords", "No savings goals are recorded."),
    ("unavailable", "Your savings goal information is currently unavailable."),
])
def test_savings_goals_empty_or_unavailable_are_explicit(state, expected):
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    assert service.reply("How are my savings goals progressing?",
                         summary=_goal_summary(state)) == expected


def test_partial_savings_goals_without_available_items_stay_unavailable():
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    summary = _goal_summary("partial", [{"state": "unavailable", "target": 100,
        "saved": None, "remaining": None, "progress": None, "goal_status": None}])
    answer = service.reply("How are my goals progressing?", summary=summary)
    assert answer == "Savings goal progress is unavailable because none of the goal information could be loaded."


def test_overfunded_goal_uses_validated_remaining_and_raw_saved_total():
    service = GroqChatService(http_client=FakeHttp(), api_key="test")
    answer = service.reply("What is my overall savings progress?",
                           summary=_goal_summary("available", [_goal(100, 120, 0, "completed")]))
    assert "PKR 120 toward a total target of PKR 100" in answer
    assert "Overall progress is 120.0%, with PKR 0 remaining." in answer


def test_general_savings_advice_remains_available_from_groq():
    http = FakeHttp(FakeResponse(body={"choices": [{"message": {
        "content": "Choose a regular amount you can save and keep it separate."}}]}))
    service = GroqChatService(http_client=http, api_key="test")
    summary = _goal_summary("available", [_goal(10000, 2000, 8000)])
    answer = service.reply("How can I improve my savings goal progress?", summary=summary)
    assert answer == "Choose a regular amount you can save and keep it separate."
    assert http.kwargs is not None


def test_zero_target_is_rejected_by_summary_validation(setup_client):
    client, _, chat = setup_client
    summary = _goal_summary("available", [{"state": "available", "target": 0,
        "saved": 0, "remaining": 0, "progress": 0, "goal_status": "active"}])
    response = post(client, {"message": "How are my goals?", "summary": summary})
    assert response.status_code == 400
    assert response.get_json()["code"] == "INVALID_SUMMARY"
    assert chat.messages == []


@pytest.mark.parametrize("reply", [None, "", "  ", [], {}, 42])
def test_invalid_chat_service_reply_returns_safe_server_error(reply):
    client = create_app(auth_service=FakeAuth(), chat_service=FakeChat(reply=reply)).test_client()
    response = post(client, {"message": "Question"})
    assert response.status_code == 502
    assert response.get_json() == {
        "status": "error", "code": "INVALID_CHAT_RESPONSE",
        "message": "The assistant is temporarily unavailable.",
    }


def test_chat_service_reply_is_trimmed_before_success_response():
    client = create_app(auth_service=FakeAuth(), chat_service=FakeChat(reply="  Safe answer.  ")).test_client()
    response = post(client, {"message": "Question"})
    assert response.status_code == 200
    assert response.get_json() == {"reply": "Safe answer."}


@pytest.mark.parametrize("section", [
    {"expenses_by_category": {"state": "available", "items": [{"category": "Food", "amount": 1200}]}},
    {"budgets": {"state": "available", "items": [{"category": "Food", "limit": 5000,
                                                       "spent": 1200, "remaining_budget": 3800,
                                                       "status": "onTrack"}]}},
    {"savings_goals": {"state": "available", "items": [{"state": "available", "target": 10000,
                                                             "saved": 2500, "remaining": 7500,
                                                             "progress": 0.25, "goal_status": "active"}]}},
    {"savings_goals": {"state": "partial", "items": [
        {"state": "available", "target": 10000, "saved": 2500, "remaining": 7500,
         "progress": 0.25, "goal_status": "active"},
        {"state": "unavailable", "target": 20000, "saved": None, "remaining": None,
         "progress": None, "goal_status": None}]}},
    {"cash_flow": {"state": "noRecords", "income": 0, "expenses": 0, "surplus": 0}},
    {"cash_flow": {"state": "unavailable", "income": None, "expenses": None, "surplus": None}},
    {"budgets": {"state": "noRecords", "items": []}},
    {"savings_goals": {"state": "noRecords", "items": []}},
])
def test_valid_summary_sections_are_accepted(setup_client, section):
    client, _, chat = setup_client
    response = post(client, {"message": "Tell me about this.",
                             "summary": {"currency": "PKR", "period": "2026-11", **section}})
    assert response.status_code == 200
    assert chat.summaries[0][next(iter(section))]["state"] in {"available", "noRecords", "unavailable", "partial"}


@pytest.mark.parametrize("summary", [
    {"currency": "USD", "period": "2026-11"},
    {"currency": "PKR", "period": "2026-13"},
    {"currency": "PKR", "period": "2026-11", "uid": "private"},
    {"currency": "PKR", "period": "2026-11", "cash_flow": {
        "state": "available", "income": True, "expenses": 2, "surplus": -1}},
    {"currency": "PKR", "period": "2026-11", "expenses_by_category": {
        "state": "available", "items": [{"category": "Food", "amount": 5, "merchant": "Shop"}]}},
    {"currency": "PKR", "period": "2026-11", "cash_flow": {
        "state": "unavailable", "income": 0, "expenses": 0, "surplus": 0}},
])
def test_invalid_summaries_are_rejected_before_chat(setup_client, summary):
    client, auth, chat = setup_client
    response = post(client, {"message": "Question", "summary": summary})
    assert response.status_code == 400
    assert response.get_json()["code"] == "INVALID_SUMMARY"
    assert auth.tokens == []
    assert chat.messages == []


def test_extra_top_level_personal_data_is_rejected(setup_client):
    client, _, chat = setup_client
    response = post(client, {"message": "Question", "uid": "victim"})
    assert response.status_code == 400
    assert chat.messages == []


def test_oversized_chat_request_is_rejected(setup_client):
    client, _, chat = setup_client
    response = post(client, {"message": "Question", "summary": {"x": "x" * (33 * 1024)}})
    assert response.status_code == 413
    assert response.get_json()["code"] == "REQUEST_TOO_LARGE"
    assert chat.messages == []


def test_missing_authorization_is_rejected(setup_client):
    client, auth, chat = setup_client
    response = post(client, {"message": "Question"}, headers={})
    assert response.status_code == 401
    assert response.get_json()["code"] == "UNAUTHENTICATED"
    assert auth.tokens == []
    assert chat.messages == []


@pytest.mark.parametrize("auth_error", [FirebaseAuthError(), FirebaseAuthError()])
def test_invalid_and_expired_firebase_tokens_are_rejected(auth_error):
    client = create_app(auth_service=FakeAuth(error=auth_error), chat_service=FakeChat()).test_client()
    response = post(client, {"message": "Question"})
    assert response.status_code == 401
    assert response.get_json()["code"] == "UNAUTHENTICATED"


def test_missing_firebase_admin_credentials_fail_closed():
    client = create_app(auth_service=FakeAuth(error=FirebaseAuthError(unavailable=True)),
                        chat_service=FakeChat()).test_client()
    response = post(client, {"message": "Question"})
    assert response.status_code == 503
    assert response.get_json()["code"] == "AUTH_UNAVAILABLE"


@pytest.mark.parametrize("body", [None, {}, {"message": "  "}, {"message": 12},
                                    {"message": "x" * 2001}, {"message": "Question", "uid": "victim"},
                                    {"message": "Question", "transactions": []}, ["Question"]])
def test_invalid_or_unexpected_chat_payload_is_rejected(setup_client, body):
    client, auth, chat = setup_client
    response = post(client, body)
    assert response.status_code == 400
    assert response.get_json()["status"] == "error"
    assert auth.tokens == []
    assert chat.messages == []


def test_malformed_json_is_rejected(setup_client):
    client, _, _ = setup_client
    response = post(client, raw="{")
    assert response.status_code == 400
    assert response.get_json()["code"] == "MALFORMED_JSON"


class FakeResponse:
    def __init__(self, status=200, body=None):
        self.status_code = status
        self._body = body if body is not None else {
            "choices": [{"message": {"content": "  Keep a small emergency fund.  "}}]
        }

    def json(self):
        if isinstance(self._body, Exception):
            raise self._body
        return self._body


class FakeHttp:
    def __init__(self, response=None, error=None):
        self.response = response or FakeResponse()
        self.error = error
        self.kwargs = None

    def post(self, url, **kwargs):
        self.kwargs = {"url": url, **kwargs}
        if self.error:
            raise self.error
        return self.response


def test_groq_success_uses_concise_prompt_configured_model_and_completion_limit():
    http = FakeHttp()
    service = GroqChatService(http_client=http, api_key="secret-for-test", model="openai/gpt-oss-120b")
    assert service.reply("What is a budget?") == "Keep a small emergency fund."
    assert http.kwargs["url"] == "https://api.groq.com/openai/v1/chat/completions"
    assert http.kwargs["headers"]["Authorization"] == "Bearer secret-for-test"
    assert http.kwargs["json"]["model"] == "openai/gpt-oss-120b"
    assert http.kwargs["json"]["max_completion_tokens"] == 384
    assert http.kwargs["json"]["include_reasoning"] is False
    assert "max_tokens" not in http.kwargs["json"]
    assert http.kwargs["json"]["messages"][0]["role"] == "system"
    prompt = http.kwargs["json"]["messages"][0]["content"]
    assert "2–4 short sentences" in prompt
    assert "40–75 words" in prompt
    assert "very simple English" in prompt
    assert "Prefer plain text" in prompt
    assert http.kwargs["timeout"] <= 30


@pytest.mark.parametrize("question", [
    "Explain in detail how an emergency fund works.",
    "Give me a step-by-step guide to making a budget.",
    "Walk me through a thorough savings plan.",
])
def test_explicitly_detailed_questions_get_a_higher_completion_limit(question):
    http = FakeHttp()
    service = GroqChatService(http_client=http, api_key="test")
    assert service.reply(question) == "Keep a small emergency fund."
    assert http.kwargs["json"]["max_completion_tokens"] == 1024
    assert "If the user explicitly asks for detail" in http.kwargs["json"]["messages"][0]["content"]


def test_personal_exact_amount_uses_deterministic_summary_value():
    http = FakeHttp()
    service = GroqChatService(http_client=http, api_key="test")
    summary = {"currency": "PKR", "period": "2026-11", "cash_flow": {
        "state": "available", "income": 100000.0, "expenses": 25000.0, "surplus": 75000.0}}
    answer = service.reply("How much did I spend this month?", summary=summary)
    assert answer == "You spent PKR 25,000 this month."
    assert http.kwargs is None


def test_summary_context_is_reduced_to_relevant_section_and_generated_numbers_rejected():
    http = FakeHttp(FakeResponse(body={"choices": [{"message": {"content": "You spent PKR 999."}}]}))
    service = GroqChatService(http_client=http, api_key="test")
    summary = {"currency": "PKR", "period": "2026-11",
               "cash_flow": {"state": "available", "income": 100.0, "expenses": 20.0, "surplus": 80.0},
               "savings_goals": {"state": "noRecords", "items": []}}
    answer = service.reply("How can I reduce my expenses?", summary=summary)
    messages = http.kwargs["json"]["messages"]
    assert '"cash_flow"' in messages[0]["content"]
    assert '"savings_goals"' not in messages[0]["content"]
    assert answer == "I can explain the pattern in your summary, but please use the exact figures shown there for amounts."


def test_multi_section_question_receives_only_both_relevant_sections():
    http = FakeHttp()
    service = GroqChatService(http_client=http, api_key="test")
    summary = {
        "currency": "PKR", "period": "2026-11",
        "cash_flow": {"state": "available", "income": 100.0, "expenses": 20.0, "surplus": 80.0},
        "budgets": {"state": "available", "items": [{"category": "Food", "limit": 50.0,
                    "spent": 20.0, "remaining_budget": 30.0, "status": "onTrack"}]},
        "savings_goals": {"state": "noRecords", "items": []},
    }
    service.reply("Compare my income with my budget", summary=summary)
    context = http.kwargs["json"]["messages"][0]["content"]
    assert '"cash_flow"' in context
    assert '"budgets"' in context
    assert '"savings_goals"' not in context


def test_missing_groq_key_is_configuration_error():
    with pytest.raises(ChatError) as error:
        GroqChatService(http_client=FakeHttp(), api_key=" ").reply("Question")
    assert error.value.http_status == 503


def test_groq_timeout_is_504():
    service = GroqChatService(http_client=FakeHttp(error=requests.Timeout()), api_key="test")
    with pytest.raises(ChatError) as error:
        service.reply("Question")
    assert error.value.http_status == 504


def test_groq_rate_limit_is_429():
    service = GroqChatService(http_client=FakeHttp(FakeResponse(429)), api_key="test")
    with pytest.raises(ChatError) as error:
        service.reply("Question")
    assert error.value.http_status == 429


def test_groq_server_failure_is_502():
    service = GroqChatService(http_client=FakeHttp(FakeResponse(503)), api_key="test")
    with pytest.raises(ChatError) as error:
        service.reply("Question")
    assert error.value.http_status == 502


@pytest.mark.parametrize("body", [{}, {"choices": []}, {"choices": [{"message": {"content": 4}}]},
                                  {"choices": [{"message": {"content": " "}}]}, ValueError("bad json")])
def test_invalid_groq_response_is_502(body):
    service = GroqChatService(http_client=FakeHttp(FakeResponse(body=body)), api_key="test")
    with pytest.raises(ChatError) as error:
        service.reply("Question")
    assert error.value.http_status == 502


def test_invalid_groq_response_logs_metadata_without_response_content(caplog):
    private_reply = "private answer text"
    response = FakeResponse(body={"choices": [{"finish_reason": "length", "message": {
        "content": " ", "reasoning": "private reasoning text"}}],
        "usage": {"completion_tokens": 384}})
    service = GroqChatService(http_client=FakeHttp(response), api_key="test")
    with pytest.raises(ChatError):
        service.reply("private prompt text")
    log = caplog.text
    assert "finish_reason=length" in log
    assert "completion_tokens=384" in log
    assert private_reply not in log
    assert "private reasoning text" not in log
    assert "private prompt text" not in log


def test_rate_limit_is_keyed_by_verified_uid():
    limiter = UserRateLimiter(limit=1, window_seconds=60)
    auth = FakeAuth(uid="trusted-uid")
    app = create_app(auth_service=auth, chat_service=FakeChat(), rate_limiter=limiter)
    client = app.test_client()
    assert post(client, {"message": "First"}).status_code == 200
    limited = post(client, {"message": "Second"})
    assert limited.status_code == 429
    assert limited.get_json()["code"] == "RATE_LIMITED"


def test_existing_backend_routes_still_respond():
    client = create_app().test_client()
    assert client.get("/health").status_code == 200
    response = client.post("/api/categorize", json={})
    assert response.status_code == 401
    prediction = client.post("/api/v1/predictions/next-month", json={"monthly_spending": []})
    assert prediction.status_code == 401


def test_auth_service_uses_verified_uid_claim_only():
    auth = FirebaseAuthService(verifier=lambda token: {"uid": "verified-user", "other": "ignored"})
    assert auth.verify_token("token") == "verified-user"
    bad = FirebaseAuthService(verifier=lambda token: {"uid": ""})
    with pytest.raises(FirebaseAuthError):
        bad.verify_token("token")


def test_auth_service_unavailable_log_contains_exception_type_only(monkeypatch, caplog):
    def unavailable_verifier():
        raise RuntimeError("synthetic credential secret")

    monkeypatch.setattr(
        FirebaseAuthService,
        "_firebase_verifier",
        staticmethod(unavailable_verifier),
    )
    with pytest.raises(FirebaseAuthError) as raised:
        FirebaseAuthService().verify_token("synthetic-bearer-token")

    assert raised.value.unavailable is True
    assert "exception_type=RuntimeError" in caplog.text
    assert "synthetic credential secret" not in caplog.text
    assert "synthetic-bearer-token" not in caplog.text
