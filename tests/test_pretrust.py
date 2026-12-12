#!/usr/bin/env python3
"""Tests for lib/spawn/pretrust.py (plan Task K2, contract lib/spawn/CONTRACT.md §2).

Ports the intent of free-agents' tests/test_fa_pre_trust.py and test_fa_pre_trust_parallel.py
against the vendored kit copy (the union of both drifted copies' guards: flock, mkstemp temp,
0600 backups keeping 5, verified re-read, home-folder refusal, realpath key), plus the K2
additions: symlink cwd keys the REALPATH, --dry-run leaves the config bytes unchanged, and
--help runs nothing. Every CLI run passes --config <tmp> and a scratch HOME; an autouse guard
proves the real ~/.claude.json is never touched.

Run: python3 -m pytest -q tests/test_pretrust.py
"""
import importlib.util
import json
import os
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "lib" / "spawn" / "pretrust.py"

_spec = importlib.util.spec_from_file_location("spawn_kit_pretrust", HELPER)
assert _spec is not None and _spec.loader is not None
pretrust = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(pretrust)

REAL_CLAUDE_JSON = os.path.realpath(os.path.expanduser("~/.claude.json"))


def _real_guard_fingerprint():
    """TMPDIR-prefixed trust keys in the real ~/.claude.json — the only thing a test could add."""
    if not os.path.exists(REAL_CLAUDE_JSON):
        return None
    with open(REAL_CLAUDE_JSON, "rb") as f:
        d = json.load(f)
    tmp = os.path.realpath(os.environ.get("TMPDIR", "/tmp"))
    proj = d.get("projects", {})
    return tuple(sorted((k, v.get("hasTrustDialogAccepted"))
                        for k, v in proj.items()
                        if isinstance(v, dict) and (k.startswith(tmp) or k.startswith("/private" + tmp))))


@pytest.fixture(autouse=True)
def speed_and_real_guard(monkeypatch):
    monkeypatch.setattr(pretrust, "VERIFY_DELAY_S", 0.0)
    before = _real_guard_fingerprint()
    yield
    assert _real_guard_fingerprint() == before, "a test wrote a trust key into the real ~/.claude.json"


@pytest.fixture
def sb(tmp_path, monkeypatch):
    monkeypatch.delenv("CLAUDE_CONFIG_DIR", raising=False)
    home = tmp_path / "home"
    home.mkdir()
    monkeypatch.setenv("HOME", str(home))
    cfg = tmp_path / "claude.json"
    target = tmp_path / "target"
    target.mkdir()
    return SimpleNamespace(home=home, cfg=cfg, target=target, tmp=tmp_path)


def run_cli(*args, home, extra_env=None):
    """Run the helper CLI with a scratch HOME and no ambient CLAUDE_CONFIG_DIR."""
    env = dict(os.environ)
    env.pop("CLAUDE_CONFIG_DIR", None)
    env["HOME"] = str(home)
    if extra_env:
        env.update(extra_env)
    return subprocess.run([sys.executable, str(HELPER), *args],
                          capture_output=True, text=True, env=env, timeout=60)


def plant(cfg: Path, data) -> bytes:
    raw = (json.dumps(data, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    cfg.write_bytes(raw)
    return raw


def load(cfg: Path):
    return json.loads(cfg.read_bytes().decode("utf-8"))


def git(cwd, *args):
    subprocess.run(["git", "-c", "user.email=t@local", "-c", "user.name=t", *args],
                   cwd=cwd, check=True, capture_output=True)


def make_repo(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    git(path, "init", "-q")
    git(path, "commit", "--allow-empty", "-q", "-m", "init")
    return path


def test_untrusted_plain_dir_gets_the_realpath_key(sb):
    plant(sb.cfg, {"projects": {}})
    res = pretrust.pre_trust(str(sb.target), config_path=str(sb.cfg))
    assert res.exit_code == 0 and res.verified and res.wrote
    key = os.path.realpath(sb.target)
    assert key in res.keys
    assert load(sb.cfg)["projects"][key]["hasTrustDialogAccepted"] is True


def test_symlink_cwd_keys_the_realpath_not_the_link(sb):
    link = sb.tmp / "link"
    link.symlink_to(sb.target)
    plant(sb.cfg, {"projects": {}})
    res = pretrust.pre_trust(str(link), config_path=str(sb.cfg))
    assert res.exit_code == 0 and res.verified
    key = os.path.realpath(sb.target)
    assert key in res.keys
    assert str(link) not in res.keys, "the symlink spelling must never become a key"
    assert key in load(sb.cfg)["projects"]


def test_worktree_writes_worktree_and_main_checkout_keys(sb):
    repo = make_repo(sb.tmp / "repo")
    git(repo, "worktree", "add", "-q", str(sb.tmp / "wt"), "-b", "feat/x")
    plant(sb.cfg, {"projects": {}})
    res = pretrust.pre_trust(str(sb.tmp / "wt"), config_path=str(sb.cfg))
    assert res.exit_code == 0 and res.verified
    keys = set(res.keys)
    assert {os.path.realpath(sb.tmp / "wt"), os.path.realpath(repo)} <= keys


def test_already_trusted_is_a_noop(sb):
    key = os.path.realpath(sb.target)
    raw = plant(sb.cfg, {"projects": {key: {"hasTrustDialogAccepted": True}}})
    res = pretrust.pre_trust(str(sb.target), config_path=str(sb.cfg))
    assert res.exit_code == 0 and res.already and not res.wrote and res.verified
    assert sb.cfg.read_bytes() == raw


def test_other_keys_and_fields_untouched(sb):
    key = os.path.realpath(sb.target)
    other = "/home/user/projet-é"
    plant(sb.cfg, {"projects": {other: {"allowedTools": {"Bash": True}, "hasTrustDialogAccepted": True}},
                   "numStartups": 7})
    res = pretrust.pre_trust(str(sb.target), config_path=str(sb.cfg))
    assert res.exit_code == 0
    d = load(sb.cfg)
    assert d["numStartups"] == 7
    assert d["projects"][other] == {"allowedTools": {"Bash": True}, "hasTrustDialogAccepted": True}
    assert d["projects"][key]["hasTrustDialogAccepted"] is True


def test_existing_project_entry_keeps_its_fields(sb):
    key = os.path.realpath(sb.target)
    plant(sb.cfg, {"projects": {key: {"allowedTools": {"Bash": True}}}})
    res = pretrust.pre_trust(str(sb.target), config_path=str(sb.cfg))
    assert res.exit_code == 0
    entry = load(sb.cfg)["projects"][key]
    assert entry["hasTrustDialogAccepted"] is True
    assert entry["allowedTools"] == {"Bash": True}


def test_home_folder_is_exit_3_and_no_write(sb):
    raw = plant(sb.cfg, {"projects": {}})
    res = pretrust.pre_trust(str(sb.home), config_path=str(sb.cfg))
    assert res.exit_code == 3 and not res.wrote
    assert sb.cfg.read_bytes() == raw


def test_not_a_directory_is_exit_3(sb):
    f = sb.tmp / "file"
    f.write_text("x")
    raw = plant(sb.cfg, {"projects": {}})
    res = pretrust.pre_trust(str(f), config_path=str(sb.cfg))
    assert res.exit_code == 3 and not res.wrote
    assert sb.cfg.read_bytes() == raw


def test_missing_explicit_config_is_exit_2_and_creates_nothing(sb):
    missing = sb.tmp / "nope.json"
    r = run_cli(str(sb.target), "--config", str(missing), home=sb.home)
    assert r.returncode == 2 and "nope.json" in r.stderr
    assert not missing.exists()


def test_unknown_flag_is_exit_2(sb):
    r = run_cli(str(sb.target), "--config", str(sb.cfg), "--bogus", home=sb.home)
    assert r.returncode == 2


def test_unparseable_config_is_exit_4_and_untouched(sb):
    sb.cfg.write_bytes(b"{not json")
    raw = sb.cfg.read_bytes()
    res = pretrust.pre_trust(str(sb.target), config_path=str(sb.cfg))
    assert res.exit_code == 4 and not res.verified
    assert sb.cfg.read_bytes() == raw


def test_dry_run_leaves_config_bytes_unchanged(sb):
    raw = plant(sb.cfg, {"projects": {}})
    res = pretrust.pre_trust(str(sb.target), config_path=str(sb.cfg), dry_run=True)
    assert res.exit_code == 0 and not res.wrote and res.keys
    assert sb.cfg.read_bytes() == raw, "--dry-run must not change one byte"
    assert list(sb.cfg.parent.glob(sb.cfg.name + ".bak.pre-trust-*")) == [], "no backup on dry-run"


def test_backup_is_mode_600_and_rotation_keeps_5(sb):
    plant(sb.cfg, {"projects": {}})
    for i in range(6):  # pre-existing backups this helper's stamp pattern matches, oldest first
        old = sb.cfg.parent / f"{sb.cfg.name}.bak.pre-trust-2026010{ i }T000000Z"
        old.write_bytes(b"old")
        os.utime(old, (1000 - i, 1000 - i))
    res = pretrust.pre_trust(str(sb.target), config_path=str(sb.cfg))
    assert res.exit_code == 0 and res.backup
    backups = sorted(sb.cfg.parent.glob(f"{sb.cfg.name}.bak.pre-trust-*"))
    assert len(backups) == 5, f"rotation must keep exactly 5, got {len(backups)}"
    assert os.path.basename(res.backup) in [b.name for b in backups]
    assert (os.stat(res.backup).st_mode & 0o777) == 0o600


def test_original_file_mode_is_preserved(sb):
    plant(sb.cfg, {"projects": {}})
    os.chmod(sb.cfg, 0o640)
    res = pretrust.pre_trust(str(sb.target), config_path=str(sb.cfg))
    assert res.exit_code == 0
    assert (os.stat(sb.cfg).st_mode & 0o777) == 0o640


def test_json_output_has_exactly_the_result_fields(sb):
    plant(sb.cfg, {"projects": {}})
    r = run_cli(str(sb.target), "--config", str(sb.cfg), "--json", home=sb.home)
    assert r.returncode == 0, r.stderr
    out = json.loads(r.stdout)
    assert set(out.keys()) == {"target", "keys", "already", "wrote", "verified", "backup", "reason"}
    assert out["verified"] is True and out["wrote"] is True


def test_help_runs_nothing(sb):
    r = run_cli("--help", home=sb.home)
    assert r.returncode == 0 and "usage" in r.stdout.lower()
    r2 = run_cli(str(sb.target), "--config", str(sb.cfg), "--help", home=sb.home)
    assert r2.returncode == 0
    assert not sb.cfg.exists(), "--help must not create or touch the config"


def test_claude_config_dir_resolution(sb):
    cfgdir = sb.tmp / "ccd"
    cfgdir.mkdir()
    r = run_cli(str(sb.target), home=sb.home, extra_env={"CLAUDE_CONFIG_DIR": str(cfgdir)})
    assert r.returncode == 0, r.stderr
    written = cfgdir / ".claude.json"
    assert written.is_file()
    assert load(written)["projects"][os.path.realpath(sb.target)]["hasTrustDialogAccepted"] is True


def test_parallel_writers_both_hold(sb):
    """The flock + mkstemp guards: two concurrent CLI writers on one config must both land."""
    a = sb.tmp / "a"
    a.mkdir()
    b = sb.tmp / "b"
    b.mkdir()
    plant(sb.cfg, {"projects": {}})
    procs = [subprocess.Popen([sys.executable, str(HELPER), str(d), "--config", str(sb.cfg)],
                              env={**os.environ, "HOME": str(sb.home), "PATH": os.environ["PATH"]},
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
             for d in (a, b)]
    for p in procs:
        assert p.wait(timeout=60) == 0
    proj = load(sb.cfg)["projects"]
    assert proj[os.path.realpath(a)]["hasTrustDialogAccepted"] is True
    assert proj[os.path.realpath(b)]["hasTrustDialogAccepted"] is True
    tmps = list(sb.cfg.parent.glob(sb.cfg.name + ".tmp.pre-trust-*"))
    assert tmps == [], f"mkstemp temp files must not survive: {tmps}"


# --- K4: bin/claude_pre_trust.py is a thin wrapper over this kit (same CLI, same API) ---------

WRAPPER = ROOT / "bin" / "claude_pre_trust.py"
SYS_PY = "/usr/bin/python3"   # what a launchd-style PATH resolves; 3.9 on this Mac


def run_wrapper(py, *args, home):
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin"}
    return subprocess.run([py, "-I", str(WRAPPER), *args], capture_output=True, text=True, env=env, timeout=60)


@pytest.mark.skipif(not os.path.exists(SYS_PY), reason="no /usr/bin/python3")
def test_wrapper_cli_runs_under_the_system_python_and_writes_the_one_key(sb):
    plant(sb.cfg, {"projects": {}})
    r = run_wrapper(SYS_PY, str(sb.target), "--config", str(sb.cfg), "--json", home=sb.home)
    assert r.returncode == 0, r.stderr
    out = json.loads(r.stdout)
    assert out["verified"] is True and out["wrote"] is True
    assert load(sb.cfg)["projects"][os.path.realpath(sb.target)] == {"hasTrustDialogAccepted": True}


def test_wrapper_is_the_kit_not_a_copy(sb):
    spec = importlib.util.spec_from_file_location("wrapper_under_test", WRAPPER)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    for name in ("pre_trust", "PreTrustResult", "resolve_keys", "main"):
        assert hasattr(mod, name), name
    assert mod.pre_trust.__code__.co_filename == str(HELPER.resolve())
    assert len(WRAPPER.read_text().splitlines()) < 60, "the wrapper must stay thin"
