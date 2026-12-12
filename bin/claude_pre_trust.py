#!/usr/bin/env python3
"""Pre-accept folder trust in Claude Code's config — thin wrapper over lib/spawn/pretrust.py.

The ONE implementation lives in the spawn kit (lib/spawn/pretrust.py: flock, mkstemp temp, 0600
backups keeping 5, verified re-read, home-folder refusal, realpath key). This file keeps the old
module name and CLI for launch-claude-session and existing callers:

  claude_pre_trust.py <dir> [--config PATH] [--dry-run] [--json]    (see lib/spawn/pretrust.py --help)

Library: `pre_trust`, `PreTrustResult`, `resolve_keys`, `main` are re-exported unchanged.
Exit codes: 0 trusted (verified) · 2 usage error · 3 not possible · 4 write failed or did not hold.
Environment: CLAUDE_CONFIG_DIR (config location override).
"""
import importlib.util
import os
import sys

_KIT = os.path.realpath(os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "lib", "spawn", "pretrust.py"))
_spec = importlib.util.spec_from_file_location("rtc_spawn_pretrust", _KIT)
if _spec is None or _spec.loader is None:  # a set-but-unreadable kit must fail loudly, never fall back
    sys.exit(f"claude_pre_trust: cannot load the spawn kit at {_KIT}")
_kit = importlib.util.module_from_spec(_spec)
sys.modules["rtc_spawn_pretrust"] = _kit  # dataclasses resolve their module through sys.modules
_spec.loader.exec_module(_kit)

PreTrustResult = _kit.PreTrustResult
pre_trust = _kit.pre_trust
resolve_keys = _kit.resolve_keys
main = _kit.main

if __name__ == "__main__":
    sys.exit(main())
