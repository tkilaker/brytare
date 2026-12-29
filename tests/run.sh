#!/bin/sh
# Tests everything that doesn't need HomeKit. Works on a Mac and on Linux.
set -eu
cd "$(dirname "$0")/.."
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -warnings-as-errors Core/*.swift tests/main.swift -o "$out/core-tests"
"$out/core-tests"
python3 tests/test_hem.py "$out/core-tests"
