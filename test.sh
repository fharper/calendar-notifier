#!/bin/bash
# Runs the planner and sign-in tests, then checks the app builds and is signed.
set -euo pipefail

cd "$(dirname "$0")"
SRC="Sources/CalendarNotifier"
mkdir -p build

echo "==> Planner tests"
swiftc -O "$SRC/Models.swift" "$SRC/Planner.swift" "$SRC/NotificationTrigger.swift" \
  "$SRC/Notifier.swift" "$SRC/Settings.swift" "$SRC/Sounds.swift" "$SRC/CalDAV.swift" "$SRC/GoogleAPI.swift" \
  Tests/PlannerTests/main.swift -o build/planner-tests
build/planner-tests

echo "==> Sign-in tests"
swiftc -O "$SRC/Models.swift" "$SRC/Config.swift" "$SRC/GoogleAuth.swift" Tests/SignInTests/main.swift -o build/sign-in-tests
build/sign-in-tests

echo "==> Build"
./build.sh

echo "==> All tests passed"
