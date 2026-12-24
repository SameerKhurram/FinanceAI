"""Backend contract and lag-model tests; dates are fixed for reproducibility."""

from datetime import date
from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import prediction_service as service
from app import create_app


class FakeAuth:
    def verify_token(self, token):
        if token != "test-token":
            from firebase_auth_service import FirebaseAuthError
            raise FirebaseAuthError("invalid")
        return "test-user"


TODAY = date(2026, 10, 15)


def history(labels=None, amounts=None):
    if labels is None:
        labels = [f"{2025 + (month - 1) // 12}-{(month - 1) % 12 + 1:02}" for month in range(1, 19)]
    if amounts is None:
        amounts = [100 + 10 * i for i in range(len(labels))]
    return {"monthly_spending": [
        {"month": label, "amount": amount} for label, amount in zip(labels, amounts)
    ]}


@pytest.fixture
def client():
    app = create_app(auth_service=FakeAuth())
    app.config.update(TESTING=True, TODAY_PROVIDER=lambda: TODAY)
    client = app.test_client()
    client.environ_base["HTTP_AUTHORIZATION"] = "Bearer test-token"
    return client


def post(client, payload):
    return client.post("/api/v1/predictions/next-month", json=payload)


def test_valid_prediction(client):
    response = post(client, history())
    body = response.get_json()
    assert response.status_code == 200
    assert body["status"] == "success"
    assert body["target_month"] == "2026-07"
    assert body["history_months"] == 18 and body["training_samples"] == 15
    assert body["model"] == "linear_regression" and "estimate" in body["disclaimer"]
    assert isinstance(body["predicted_spending"], float)


def test_prediction_requires_authentication():
    client = create_app(auth_service=FakeAuth()).test_client()
    assert post(client, history()).status_code == 401


def test_prediction_rejects_unexpected_top_level_fields(client):
    payload = history()
    payload["uid"] = "another-user"
    assert post(client, payload).status_code == 400


def test_unsorted_input_is_sorted(client):
    entries = history()["monthly_spending"]
    response = post(client, {"monthly_spending": list(reversed(entries))})
    assert response.status_code == 200
    assert response.get_json()["predicted_spending"] == post(client, history()).get_json()["predicted_spending"]


@pytest.mark.parametrize("count", [6, 12, 17])
def test_fewer_than_eighteen_months(client, count):
    response = post(client, {"monthly_spending": history()["monthly_spending"][:count]})
    assert response.status_code == 422
    assert response.get_json()["code"] == "INSUFFICIENT_HISTORY"
    assert response.get_json()["available_months"] == count
    assert response.get_json()["required_months"] == 18
    assert response.get_json()["message"] == "At least 18 completed months are required."


def test_more_than_eighteen_uses_all_history(client):
    labels = [f"{2024 + (month - 1) // 12}-{(month - 1) % 12 + 1:02}" for month in range(7, 31)]
    response = post(client, history(labels))
    assert response.status_code == 200
    assert response.get_json()["history_months"] == 24
    assert response.get_json()["training_samples"] == 21


@pytest.mark.parametrize("change,code", [
    (lambda e: e.append(dict(e[0])), "DUPLICATE_MONTH"),
    (lambda e: e[0].update(month="2026-1"), "INVALID_MONTH"),
    (lambda e: e[0].update(month="2026-13"), "INVALID_MONTH"),
    (lambda e: e[0].update(amount=-1), "INVALID_AMOUNT"),
    (lambda e: e[0].update(amount="100"), "INVALID_AMOUNT"),
    (lambda e: e[0].update(amount=True), "INVALID_AMOUNT"),
    (lambda e: e[0].update(amount=float("nan")), "INVALID_AMOUNT"),
    (lambda e: e[0].update(amount=float("inf")), "INVALID_AMOUNT"),
    (lambda e: e[0].update(month="2026-10"), "INCOMPLETE_OR_FUTURE_MONTH"),
    (lambda e: e[0].update(month="2026-11"), "INCOMPLETE_OR_FUTURE_MONTH"),
])
def test_invalid_entries(client, change, code):
    entries = history()["monthly_spending"]
    change(entries)
    response = post(client, {"monthly_spending": entries})
    assert response.status_code == 422
    assert response.get_json()["code"] == code


def test_explicit_zero_month_allowed(client):
    payload = history()
    payload["monthly_spending"][0]["amount"] = 0
    assert post(client, payload).status_code == 200


def test_gap_is_not_zero_filled(client):
    labels = [f"{year}-{month:02}" for year, start in [(2023, 1), (2023, 7), (2024, 1), (2024, 7), (2025, 1), (2026, 7)] for month in range(start, start + 3)]
    payload = history(labels)
    response = post(client, payload)
    assert response.get_json()["code"] == "INSUFFICIENT_TRAINING_SAMPLES"
    assert response.get_json()["available_samples"] == 0


def test_latest_three_must_be_consecutive(client):
    payload = history()
    payload["monthly_spending"][16]["month"] = "2024-12"
    assert post(client, payload).get_json()["code"] == "NON_CONSECUTIVE_LATEST_MONTHS"


def test_lag_features_and_numeric_calendar_month():
    ordered = service.validate_history(history([f"2026-{month:02}" for month in range(1, 7)]), today=TODAY)
    features, targets = service.build_training_rows(ordered)
    assert features == [[120, 110, 100, 4], [130, 120, 110, 5], [140, 130, 120, 6]]
    assert targets == [130, 140, 150]


def test_older_gap_does_not_bridge_training_rows():
    labels = ["2025-08", "2025-09", "2025-10", "2025-12", "2026-01", "2026-02", "2026-03"]
    ordered = service.validate_history(history(labels, list(range(1, 8))), today=TODAY)
    features, targets = service.build_training_rows(ordered)
    assert features == [[6, 5, 4, 3]] and targets == [7]


def test_december_to_january(client):
    labels = [f"{2024 + (month - 1) // 12}-{(month - 1) % 12 + 1:02}" for month in range(7, 25)]
    response = post(client, history(labels))
    assert response.get_json()["target_month"] == "2026-01"


def test_finite_prediction(client):
    value = post(client, history()).get_json()["predicted_spending"]
    assert service.math.isfinite(value) and value >= 0


@pytest.mark.parametrize("raw,expected", [(250.0, 250.0), (-23.4, 265.0), (600.0, 265.0)])
def test_reasonable_prediction_or_recent_average_fallback(monkeypatch, raw, expected):
    class StubModel:
        def fit(self, x, y):
            return self
        def predict(self, x):
            return [raw]
    monkeypatch.setattr(service, "LinearRegression", StubModel)
    assert service.predict_next_month(history(), today=TODAY)["predicted_spending"] == expected


def test_real_financeai_history_falls_back_to_40775(client):
    amounts = [32000, 34500, 31000, 36000, 33500, 37000, 35000, 38500, 34000,
               39000, 36500, 40000, 26000, 24500, 27000, 29000, 67900, 46000, 35550]
    labels = [f"{2025 + (month - 1) // 12}-{(month - 1) % 12 + 1:02}" for month in range(4, 23)]
    client.application.config["TODAY_PROVIDER"] = lambda: date(2026, 11, 3)
    response = post(client, history(labels, amounts))
    assert response.status_code == 200
    body = response.get_json()
    assert body["target_month"] == "2026-11"
    assert body["predicted_spending"] == pytest.approx(40775.0)
    assert body["model"] == "linear_regression"


@pytest.mark.parametrize("body,content_type,code", [
    ("{broken", "application/json", "MALFORMED_JSON"),
    ("", "application/json", "MALFORMED_JSON"),
    ("hello", "text/plain", "MALFORMED_JSON"),
])
def test_invalid_json_body(client, body, content_type, code):
    response = client.post("/api/v1/predictions/next-month", data=body, content_type=content_type)
    assert response.status_code == 400 and response.get_json()["code"] == code


@pytest.mark.parametrize("payload", [{}, {"monthly_spending": "bad"}, {"monthly_spending": {}}])
def test_missing_or_wrong_history(client, payload):
    response = post(client, payload)
    assert response.status_code == 400 and response.get_json()["code"] == "INVALID_REQUEST"


def test_model_failure_is_safe(client, monkeypatch):
    class BrokenModel:
        def fit(self, x, y):
            raise RuntimeError("private model details")
    monkeypatch.setattr(service, "LinearRegression", BrokenModel)
    response = post(client, history())
    assert response.status_code == 500
    assert response.get_json()["code"] == "PREDICTION_FAILED"
    assert "private model details" not in response.get_data(as_text=True)


def test_nonfinite_model_result_is_error(monkeypatch):
    class NonfiniteModel:
        def fit(self, x, y):
            return self
        def predict(self, x):
            return [float("inf")]
    monkeypatch.setattr(service, "LinearRegression", NonfiniteModel)
    with pytest.raises(service.PredictionError, match="Unable to generate") as error:
        service.predict_next_month(history(), today=TODAY)
    assert error.value.code == "PREDICTION_FAILED"
