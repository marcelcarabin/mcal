#!/bin/bash
# Build Mcal.app. Usage: ./build.sh [destination.app]
set -euo pipefail
cd "$(dirname "$0")"
APP="${1:-$HOME/Applications/Mcal.app}"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 \
    -target "$(uname -m)-apple-macosx14.0" \
    Sources/main.swift -o "$APP/Contents/MacOS/Mcal"
cp Info.plist "$APP/Contents/Info.plist"
# A stable signing identity keeps the calendar permission across rebuilds; ad hoc signing is the fallback.
IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"
