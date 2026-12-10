#!/bin/zsh
# Build and run the core tests (no device needed). Usage: Tests/run.sh
set -e
cd "${0:A:h}/.."
OUT=$(mktemp -d)
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swiftc -swift-version 5 -o "$OUT/coretests" DeviceCheckIn/Core/*.swift Tests/main.swift
SOCK="$OUT/fake-usbmuxd.sock"
python3 Tests/fake_usbmuxd.py "$SOCK" > "$OUT/fake.log" 2>&1 &
FAKE=$!
for i in {1..50}; do [[ -S "$SOCK" ]] && break; perl -e 'select(undef,undef,undef,0.1)'; done
"$OUT/coretests" "$OUT" "$SOCK"; RC=$?
kill $FAKE 2>/dev/null
if [[ -n "$KEEP" ]]; then echo "kept: $OUT"; else rm -rf "$OUT"; fi
exit $RC
