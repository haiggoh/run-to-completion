#!/bin/bash
# floor probe fixture — known-good control: plain bash must pass under the floor bash 3.2.
# See README "Floor lab".
case "${1:-}" in -h|--help) echo "usage: plain.sh - floor probe fixture, takes no arguments"; exit 0 ;; esac
set -e
x=hello
for i in 1 2 3; do echo "plain ok $i: $x"; done
[ "$x" = "hello" ] && echo plain-good
