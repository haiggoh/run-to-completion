#!/usr/bin/env python3
# /// script
# requires-python = ">=3.12"
# dependencies = ["idna"]
# ///
# floor probe fixture — PEP 723 proof: run via `uv run --script` at the base floor; uv fetches
# the interpreter and the dependency without admin rights. Must print pep723-ok and exit 0.
import sys

if len(sys.argv) > 1:
    if sys.argv[1] in ("-h", "--help"):
        print("usage: pep723.py — PEP 723 floor probe fixture, takes no arguments")
        raise SystemExit(0)
    print(f"pep723.py: unknown argument: {sys.argv[1]}", file=sys.stderr)
    raise SystemExit(2)

import idna  # PEP 723 dependency — resolved by `uv run --script`, not by the repo env

print("pep723-ok", idna.__version__)
