#!/bin/sh
# Tests the face-to-face trade rules (Phone/Trade/TradeProtocol.swift) on the Mac.
set -e
cd "$(dirname "$0")/.."
out="${TMPDIR:-/tmp}/tamapoke-test-trade"
swiftc -swift-version 5 -O -o "$out" Phone/Trade/TradeProtocol.swift tools/test_trade/main.swift
"$out"
