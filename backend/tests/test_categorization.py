"""Expense categorization service and Flask contract tests."""

from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import categorization_service as service
from app import create_app


class FakeAuth:
    def verify_token(self, token):
        if token != "test-token":
            from firebase_auth_service import FirebaseAuthError
            raise FirebaseAuthError("invalid")
        return "test-user"


class FakeVectorizer:
    vocabulary_ = {"word": 0}

    def transform(self, descriptions):
        return descriptions


class FakeModel:
    classes_ = ["Bills", "Entertainment", "Food", "Health", "Shopping", "Travel"]
    n_features_in_ = 1

    def __init__(self, confidence=0.8):
        self.confidence = confidence

    def predict_proba(self, features):
        remainder = (1 - self.confidence) / 5
        return [[remainder, remainder, self.confidence, remainder, remainder, remainder]]


def fake_service(confidence=0.8):
    return service.CategorizationService(model=FakeModel(confidence), vectorizer=FakeVectorizer())


@pytest.mark.parametrize("confidence,category", [(0.39, "Other"), (0.40, "Food"), (0.80, "Food")])
def test_threshold_and_result(confidence, category):
    result = fake_service(confidence).categorize("  KFC dinner  ")
    assert result == {"predicted_category": "Food", "category": category, "confidence": confidence}


@pytest.mark.parametrize("description", [None, "", "  ", 42, ["KFC"], {"text": "KFC"}])
def test_invalid_description(description):
    with pytest.raises(service.CategorizationError) as error:
        fake_service().categorize(description)
    assert error.value.http_status == 400
    assert error.value.code == "INVALID_DESCRIPTION"


@pytest.mark.parametrize("broken", ["vectorizer", "model"])
def test_prediction_failure_is_safe(broken):
    classifier = fake_service()
    def fail(_):
        raise RuntimeError("private details")
    if broken == "vectorizer":
        classifier.vectorizer.transform = fail
    else:
        classifier.model.predict_proba = fail
    with pytest.raises(service.CategorizationError) as error:
        classifier.categorize("KFC")
    assert error.value.code == "CATEGORIZATION_FAILED"
    assert "private details" not in error.value.message


def test_missing_artifact(monkeypatch, tmp_path):
    monkeypatch.setattr(service, "ARTIFACT_DIRECTORY", tmp_path)
    with pytest.raises(service.ArtifactLoadError):
        service.CategorizationService()


def test_corrupt_and_incompatible_artifacts(monkeypatch, tmp_path):
    monkeypatch.setattr(service, "ARTIFACT_DIRECTORY", tmp_path)
    (tmp_path / "expense_categorization_model.joblib").write_bytes(b"corrupt")
    with pytest.raises(service.ArtifactLoadError):
        service.CategorizationService()
    with pytest.raises(service.ArtifactLoadError):
        service.CategorizationService(model=object(), vectorizer=FakeVectorizer())


def test_artifacts_loaded_once_per_service(monkeypatch):
    loads = []
    def load(path):
        loads.append(path.name)
        return FakeModel() if "model" in path.name else FakeVectorizer()
    monkeypatch.setattr(service.joblib, "load", load)
    classifier = service.CategorizationService()
    classifier.categorize("one")
    classifier.categorize("two")
    assert len(loads) == 2


@pytest.fixture
def client():
    client = create_app(categorization_service=fake_service(), auth_service=FakeAuth()).test_client()
    client.environ_base["HTTP_AUTHORIZATION"] = "Bearer test-token"
    return client


def test_route_success_and_extra_amount(client):
    response = client.post("/api/categorize", json={"description": "KFC dinner", "amount": 100})
    assert response.status_code == 200
    assert response.get_json() == {"predicted_category": "Food", "category": "Food", "confidence": 0.8}


def test_route_requires_authentication():
    client = create_app(categorization_service=fake_service(), auth_service=FakeAuth()).test_client()
    assert client.post("/api/categorize", json={"description": "KFC"}).status_code == 401


@pytest.mark.parametrize("payload", [
    {"description": "KFC", "unexpected": True},
    {"description": "KFC", "amount": True},
    {"description": "KFC", "amount": float("inf")},
    {"description": "KFC", "amount": -1},
])
def test_route_rejects_invalid_fields(client, payload):
    assert client.post("/api/categorize", json=payload).status_code == 400


@pytest.mark.parametrize("data,content_type", [("{bad", "application/json"), ("hello", "text/plain")])
def test_malformed_json(client, data, content_type):
    response = client.post("/api/categorize", data=data, content_type=content_type)
    assert response.status_code == 400
    assert response.get_json()["code"] == "MALFORMED_JSON"


def test_invalid_json_shape_and_description(client):
    assert client.post("/api/categorize", json=[]).get_json()["code"] == "INVALID_REQUEST"
    for payload in ({}, {"description": None}, {"description": "  "}, {"description": 12}):
        response = client.post("/api/categorize", json=payload)
        assert response.status_code == 400
        assert response.get_json()["code"] == "INVALID_DESCRIPTION"


def test_route_internal_failure_hides_details():
    class BrokenService:
        def categorize(self, description):
            raise RuntimeError("private details")
    client = create_app(categorization_service=BrokenService(), auth_service=FakeAuth()).test_client()
    client.environ_base["HTTP_AUTHORIZATION"] = "Bearer test-token"
    response = client.post("/api/categorize", json={"description": "KFC"})
    assert response.status_code == 500
    assert response.get_json()["code"] == "CATEGORIZATION_FAILED"
    assert "private details" not in response.get_data(as_text=True)


def test_health(client):
    response = client.get("/health")
    assert response.status_code == 200


def test_real_artifact_smoke():
    result = service.CategorizationService().categorize("KFC dinner")
    assert result["predicted_category"] in service.ML_CATEGORIES
    assert result["category"] in service.ML_CATEGORIES | {"Other"}
    assert 0 <= result["confidence"] <= 1


def test_real_model_conservative_health_abstention_and_regressions():
    classifier = service.CategorizationService()
    cases = [
        ("Financial Safeguard Test", "Health", "Other"),
        ("Random test transaction", "Health", "Other"),
        ("Blood test", "Health", "Health"),
        ("Lab test", "Health", "Health"),
        ("Medical test at hospital", "Health", "Health"),
        ("Hospital consultation", "Health", "Health"),
        ("Uber ride to office", "Travel", "Travel"),
        ("Grocery shopping", "Food", "Food"),
        ("Personal expense", "Shopping", "Other"),
        ("FINANCIAL SAFEGUARD TEST", "Health", "Other"),
    ]

    for description, predicted, category in cases:
        result = classifier.categorize(description)
        assert result["predicted_category"] == predicted, description
        assert result["category"] == category, description
        assert set(result) == {"predicted_category", "category", "confidence"}
        assert 0 <= result["confidence"] <= 1

    generic = classifier.categorize("Financial Safeguard Test")
    assert generic["confidence"] == pytest.approx(0.8787293252660147)
