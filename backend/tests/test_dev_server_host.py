"""Tests for the opt-in private-LAN development bind address."""

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import _development_bind_host


def test_development_server_defaults_to_loopback(monkeypatch):
    monkeypatch.delenv("FINANCEAI_DEV_BIND_HOST", raising=False)
    assert _development_bind_host() == "127.0.0.1"


def test_development_server_accepts_explicit_loopback(monkeypatch):
    monkeypatch.setenv("FINANCEAI_DEV_BIND_HOST", "127.0.0.1")
    assert _development_bind_host() == "127.0.0.1"


def test_development_server_accepts_specific_private_ipv4(monkeypatch):
    monkeypatch.setenv("FINANCEAI_DEV_BIND_HOST", "192.168.1.20")
    assert _development_bind_host() == "192.168.1.20"


@pytest.mark.parametrize("host", ["0.0.0.0", "8.8.8.8", "hostname"])
def test_development_server_rejects_unsafe_bind_addresses(monkeypatch, host):
    monkeypatch.setenv("FINANCEAI_DEV_BIND_HOST", host)
    with pytest.raises(RuntimeError):
        _development_bind_host()
