"""Offline checks for production startup and Firebase project isolation."""

import base64
import builtins
import json
import runpy
import sys
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock

import firebase_admin
from firebase_admin import credentials
from firebase_admin._token_gen import TokenVerifier
import pytest

BACKEND = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BACKEND))
from firebase_auth_service import FirebaseAuthError, FirebaseAuthService

PROD = "financeai-52905"
DEV = "financeai-development"


@pytest.fixture(autouse=True)
def no_network(monkeypatch):
    def forbidden(*args, **kwargs):
        raise AssertionError("Network access is forbidden in production startup tests")

    monkeypatch.setattr("socket.socket.connect", forbidden)
    for key in ("FIREBASE_PROJECT_ID", "GOOGLE_APPLICATION_CREDENTIALS",
                "FIREBASE_AUTH_EMULATOR_HOST", "FIRESTORE_EMULATOR_HOST"):
        monkeypatch.delenv(key, raising=False)


@pytest.fixture
def configured(monkeypatch, tmp_path):
    path = tmp_path / "synthetic-credential.json"
    path.write_text(json.dumps({"type": "service_account", "project_id": PROD}), encoding="utf-8")
    monkeypatch.setenv("FIREBASE_PROJECT_ID", PROD)
    monkeypatch.setenv("GOOGLE_APPLICATION_CREDENTIALS", str(path))
    monkeypatch.setattr(firebase_admin, "get_app", Mock(side_effect=ValueError))
    certificate = Mock(return_value=object())
    initialize = Mock(return_value=object())
    monkeypatch.setattr(credentials, "Certificate", certificate)
    monkeypatch.setattr(firebase_admin, "initialize_app", initialize)
    monkeypatch.setitem(sys.modules, "app", SimpleNamespace(app=object()))
    return SimpleNamespace(path=path, certificate=certificate, initialize=initialize)


def startup():
    return runpy.run_path(str(BACKEND / "render_prod_wsgi.py"))


def test_valid_production_startup(configured):
    result = startup()
    assert result["app"] is sys.modules["app"].app
    configured.certificate.assert_called_once_with({"type": "service_account", "project_id": PROD})
    configured.initialize.assert_called_once_with(
        configured.certificate.return_value, options={"projectId": PROD})


@pytest.mark.parametrize("project", [None, DEV, "another-project"])
def test_wrong_or_missing_project_fails_before_flask(configured, monkeypatch, project):
    if project is None:
        monkeypatch.delenv("FIREBASE_PROJECT_ID")
    else:
        monkeypatch.setenv("FIREBASE_PROJECT_ID", project)
    original_import = builtins.__import__

    def guard(name, *args, **kwargs):
        if name == "app":
            pytest.fail("Flask imported before validation")
        return original_import(name, *args, **kwargs)

    monkeypatch.setattr(builtins, "__import__", guard)
    with pytest.raises(RuntimeError, match="production Firebase project"):
        startup()
    configured.initialize.assert_not_called()


@pytest.mark.parametrize("case", ["unset", "missing", "invalid", "development", "other", "wrong_type"])
def test_bad_credential_rejected(configured, monkeypatch, case):
    if case == "unset":
        monkeypatch.delenv("GOOGLE_APPLICATION_CREDENTIALS")
    elif case == "missing":
        configured.path.unlink()
    elif case == "invalid":
        configured.path.write_text("{", encoding="utf-8")
    else:
        project = DEV if case == "development" else "another-project" if case == "other" else PROD
        kind = "authorized_user" if case == "wrong_type" else "service_account"
        configured.path.write_text(json.dumps({"type": kind, "project_id": project}), encoding="utf-8")
    with pytest.raises(RuntimeError):
        startup()
    configured.certificate.assert_not_called()
    configured.initialize.assert_not_called()


@pytest.mark.parametrize("name", ["FIREBASE_AUTH_EMULATOR_HOST", "FIRESTORE_EMULATOR_HOST"])
def test_emulator_configuration_rejected(configured, monkeypatch, name):
    monkeypatch.setenv(name, "localhost:9099")
    with pytest.raises(RuntimeError, match="emulators"):
        startup()
    configured.initialize.assert_not_called()


def test_existing_default_app_rejected(configured, monkeypatch):
    monkeypatch.setattr(firebase_admin, "get_app", Mock(return_value=object()))
    with pytest.raises(RuntimeError, match="already exists"):
        startup()
    configured.initialize.assert_not_called()


def test_invalid_certificate_error_is_sanitized(configured, monkeypatch):
    monkeypatch.setattr(credentials, "Certificate", Mock(side_effect=ValueError("sensitive detail")))
    with pytest.raises(RuntimeError, match="Unable to initialize") as error:
        startup()
    assert "sensitive detail" not in str(error.value)
    configured.initialize.assert_not_called()


def _synthetic_token(project):
    def encode(value):
        return base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip("=")

    return ".".join((encode({"alg": "RS256", "kid": "synthetic"}),
                     encode({"aud": project, "iss": "https://securetoken.google.com/" + project,
                             "sub": "synthetic-user"}), "c2ln"))


def test_sdk_rejects_development_token_for_production(monkeypatch):
    # Exercise the SDK's actual issuer/audience checks with signature verification mocked.
    signature_check = Mock(return_value={"sub": "synthetic-user"})
    monkeypatch.setattr("firebase_admin._token_gen.google.oauth2.id_token.verify_token", signature_check)
    verifier = TokenVerifier(SimpleNamespace(project_id=PROD, options={}))
    service = FirebaseAuthService(verifier=verifier.verify_id_token)
    with pytest.raises(FirebaseAuthError) as error:
        service.verify_token(_synthetic_token(DEV))
    assert not error.value.unavailable
    signature_check.assert_not_called()
    assert service.verify_token(_synthetic_token(PROD)) == "synthetic-user"
    signature_check.assert_called_once()
