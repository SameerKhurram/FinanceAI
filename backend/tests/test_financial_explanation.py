import json
import sys
from pathlib import Path

import pytest
import requests

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import create_app, UserRateLimiter
from financial_explanation_service import FinancialExplanationService
from chat_service import GroqChatService
from firebase_auth_service import FirebaseAuthError


def cash(period, income=10000, expenses=4000):
    return {"currency": "PKR", "period": period, "cash_flow": {
        "state": "available", "income": income, "expenses": expenses,
        "surplus": income - expenses}}


def request(mode="change", summary=None, other=None, category=None, detail=False):
    return {"mode": mode, "summary": summary or cash("2026-01"),
            "comparison_summary": other, "category": category, "detail": detail,
            "reference_date": "2026-01-15T12:00:00+05:00"}


class Http:
    def __init__(self, result=None, error=None, status=200):
        self.result, self.error, self.status, self.calls = result, error, status, []

    def post(self, *args, **kwargs):
        self.calls.append(kwargs)
        if self.error:
            raise self.error
        owner = self
        class Response:
            status_code = owner.status
            def json(self):
                return {"choices": [{"message": {"content": owner.result}}]}
        return Response()


@pytest.mark.parametrize(("before", "direction"), [(3000, "rose"), (5000, "fell"), (4000, "both")])
def test_changes_are_calculated_and_cause_is_not_invented(before, direction):
    service = FinancialExplanationService(api_key="")
    reply = service.explain(request(summary=cash("2026-01"), other=cash("2025-12", expenses=before)))
    assert direction in reply
    assert "cannot establish its cause" in reply
    if before != 4000:
        assert "PKR 1,000" in reply


def test_budget_guidance_uses_limits_and_overspending():
    summary = {"currency": "PKR", "period": "2026-01", "budgets": {
        "state": "available", "items": [
            {"category": "Food", "limit": 1000, "spent": 1200, "remaining_budget": -200, "status": "exceeded"},
            {"category": "Travel", "limit": 2000, "spent": 800, "remaining_budget": 1200, "status": "onTrack"}]}}
    http = Http(json.dumps({"suggestion": "adjust_budget", "extra": None, "style": "conversational"}))
    reply = FinancialExplanationService(http_client=http, api_key="test").explain(
        request("budget", summary=summary))
    assert "Food" in reply and "over by PKR 200" in reply
    assert "future months" in reply
    body = json.dumps(http.calls[0]["json"]["messages"])
    assert "1200" not in body and "1000" not in body and "remaining_budget" not in body


@pytest.mark.parametrize("http", [
    Http(error=requests.Timeout()), Http(error=requests.ConnectionError()),
    Http(status=429), Http("not json"),
    Http('{"suggestion":"save_surplus","extra":null,"style":"direct","amount":99999}'),
    Http('{"suggestion":"invented","extra":null,"style":"direct"}'),
])
def test_provider_failures_and_invented_numbers_use_safe_fallback(http):
    reply = FinancialExplanationService(http_client=http, api_key="test").explain(request("save"))
    assert "PKR 6,000" in reply
    assert "99999" not in reply
    assert "surplus" in reply


def test_missing_data_and_category_change():
    service = FinancialExplanationService(api_key="")
    missing = {"currency": "PKR", "period": "2026-01",
               "expenses_by_category": {"state": "unavailable", "items": []}}
    prior = {"currency": "PKR", "period": "2025-12",
             "expenses_by_category": {"state": "available", "items": [{"category": "Food", "amount": 2000}]}}
    assert "unavailable" in service.explain(request(summary=missing, other=prior, category="Food"))
    missing["expenses_by_category"] = {"state": "available", "items": [{"category": "Food", "amount": 4000}]}
    reply = service.explain(request(summary=missing, other=prior, category="Food"))
    assert "Food spending rose by PKR 2,000" in reply
    with pytest.raises(ValueError):
        service.explain(request(summary=missing, other=missing, category="Food"))


def test_endpoint_requires_auth_and_shares_rate_limit():
    class Auth:
        def verify_token(self, token):
            if token != "valid":
                raise FirebaseAuthError()
            return "user"
    app = create_app(auth_service=Auth(), explanation_service=FinancialExplanationService(api_key=""),
                     rate_limiter=UserRateLimiter(limit=1))
    client = app.test_client()
    url = "/api/v1/chat/explain"
    assert client.post(url, json=request("save")).status_code == 401
    assert client.post(url, json=request("save"), headers={"Authorization": "Bearer invalid"}).status_code == 401
    headers = {"Authorization": "Bearer valid"}
    assert client.post(url, json=request("save"), headers=headers).status_code == 200
    assert client.post(url, json=request("save"), headers=headers).status_code == 429


def test_legacy_personalized_prose_rejects_written_numbers():
    http = Http("You spent five thousand rupees.")
    reply = GroqChatService(http_client=http, api_key="test").reply(
        "How can I reduce expenses?", summary=cash("2026-01"))
    assert "exact figures" in reply
    assert "five thousand" not in reply
