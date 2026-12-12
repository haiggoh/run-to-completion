"""Tests for lib/tls/tls_trust.py (contract section 4). Pure stdlib stubs: no network, no real truststore."""
import importlib.util
import ssl
import subprocess
import sys
import types
from pathlib import Path

import pytest

KIT = Path(__file__).resolve().parent.parent / "lib" / "tls" / "tls_trust.py"


def load():
    """Fresh module per test, loaded by path with a unique name (the contract's loading recipe)."""
    spec = importlib.util.spec_from_file_location(f"tls_trust_under_test_{id(object())}", KIT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


@pytest.fixture
def fake_truststore(monkeypatch):
    calls = []
    ts = types.ModuleType("truststore")
    ts.inject_into_ssl = lambda: calls.append(1)
    ts.SSLContext = ssl.SSLContext
    monkeypatch.setitem(sys.modules, "truststore", ts)
    return calls


@pytest.fixture
def no_truststore(monkeypatch):
    monkeypatch.setitem(sys.modules, "truststore", None)  # None makes `import truststore` raise ImportError


def test_inject_present_returns_true_and_patches_once(fake_truststore):
    mod = load()
    assert mod.inject() is True
    assert fake_truststore == [1]


def test_inject_absent_returns_false_without_raising(no_truststore):
    assert load().inject() is False


def test_inject_twice_is_one_patch_and_same_result(fake_truststore):
    mod = load()
    assert mod.inject() is True
    assert mod.inject() is True
    assert fake_truststore == [1]


def test_inject_absent_twice_stays_false(no_truststore):
    mod = load()
    assert (mod.inject(), mod.inject()) == (False, False)


def test_inject_never_raises_when_injection_blows_up(monkeypatch):
    ts = types.ModuleType("truststore")

    def boom():
        raise RuntimeError("unsupported")

    ts.inject_into_ssl = boom
    monkeypatch.setitem(sys.modules, "truststore", ts)
    assert load().inject() is False


def test_client_context_keeps_verification_on(no_truststore):
    ctx = load().client_context()
    assert ctx.verify_mode == ssl.CERT_REQUIRED
    assert ctx.check_hostname is True
    assert not (ctx.verify_flags & ssl.VERIFY_X509_STRICT)


def _run(*args):
    return subprocess.run([sys.executable, "-I", str(KIT), *args], capture_output=True, text=True, timeout=30)


def test_help_exits_zero_and_runs_nothing():
    r = _run("--help")
    assert r.returncode == 0 and "--check" in r.stdout


def test_check_prints_state_line():
    r = _run("--check")
    assert r.returncode == 0
    assert r.stdout.strip() in ("truststore: active", "truststore: unavailable")


def test_unknown_flag_exits_2():
    assert _run("--bogus").returncode == 2
