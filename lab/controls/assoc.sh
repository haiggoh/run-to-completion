#!/bin/bash
# requires: bash>=4 (door: bin/floor-sandbox.sh)
# floor probe fixture — known-bad control: associative arrays need bash 4+; the floor bash is
# 3.2, so this MUST fail (probe verdict CRASH). See README "Floor lab".
case "${1:-}" in -h|--help) echo "usage: assoc.sh - floor probe fixture, takes no arguments"; exit 0 ;; esac
set -e
declare -A m
m[a]=1
echo "assoc ok: ${m[a]}"
