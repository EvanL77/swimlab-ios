#!/bin/sh
# Runs MediaPipe in the app on one raw RGBA still (see SwimLab/App/ExtractionProbe.swift).
#   Tools/probe-image.sh <file.rgba> <width> <height> <output-dir>
set -e
SRC="$1"; W="$2"; H="$3"; OUT="$4"
BUNDLE=LyonsLLC.SwimLabAI
NAME="$(basename "$SRC")"
DATA="$(xcrun simctl get_app_container booted $BUNDLE data)"
mkdir -p "$DATA/Documents" "$OUT"
cp "$SRC" "$DATA/Documents/$NAME"
xcrun simctl terminate booted $BUNDLE 2>/dev/null || true
xcrun simctl launch booted $BUNDLE -SwimLabProbeImage "$NAME" -SwimLabProbeWidth "$W" -SwimLabProbeHeight "$H" >/dev/null
waited=0
until [ -f "$DATA/Documents/AutoRun/$NAME.landmarks.json" ] || [ $waited -ge 30 ]; do sleep 1; waited=$((waited + 1)); done
mv "$DATA/Documents/AutoRun/$NAME.landmarks.json" "$OUT/"
rm -f "${DATA:?}/Documents/${NAME:?}"
