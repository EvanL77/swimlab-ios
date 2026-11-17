#!/bin/sh
# Installs the Debug build and opens one clip in the booted Simulator, leaving
# the result on screen (see SwimLab/App/AutoRun.swift).
#   Tools/open-clip.sh <path-to-clip>
set -e
BUNDLE=LyonsLLC.SwimLabAI
NAME="$(basename "$1")"
xcrun simctl install booted "$(dirname "$0")/../build/dd/Build/Products/Debug-iphonesimulator/SwimLab.app"
DATA="$(xcrun simctl get_app_container booted $BUNDLE data)"
mkdir -p "$DATA/Documents"
cp "$1" "$DATA/Documents/$NAME"
rm -f "${DATA:?}/Documents/AutoRun/${NAME:?}.summary.json"
xcrun simctl terminate booted $BUNDLE 2>/dev/null || true
xcrun simctl launch booted $BUNDLE -SwimLabAutoRun "$NAME" >/dev/null
until [ -f "$DATA/Documents/AutoRun/$NAME.summary.json" ]; do sleep 1; done
sleep 1
