#!/bin/sh
# Runs the hand-labelled web clips through the app in the booted Simulator and
# collects what it reports. Needs a Debug build installed (./build.sh) and
# the clips from swimlab-web/data/clips.
#
#   Tools/run-clips.sh <clips-dir> <output-dir> [clip ...]
#
# Each clip is copied into the app's Documents folder and the app is launched
# with -SwimLabAutoRun <clip> (see SwimLab/App/AutoRun.swift), which sends it
# through the same session, extractor and engine as a picked video. Output:
# <clip>.summary.json, <clip>.json (exported landmarks) and <clip>.png.
set -e
CLIPS="$1"; OUT="$2"; shift 2
BUNDLE=LyonsLLC.SwimLabAI
APP="$(dirname "$0")/../build/dd/Build/Products/Debug-iphonesimulator/SwimLab.app"
[ $# -gt 0 ] || set -- ben.MOV jcc_v2.mov ben2.MOV evan2.MOV yt_short.mp4 wiffen.mov ncaa.MOV 1500.mov 100.mov 50.mov
mkdir -p "$OUT"
xcrun simctl install booted "$APP"
DATA="$(xcrun simctl get_app_container booted $BUNDLE data)"
mkdir -p "$DATA/Documents"
for clip in "$@"; do
  src="$(find "$CLIPS" -name "$clip" -not -path '*/livestream/*' | head -1)"
  [ -n "$src" ] || { echo "missing $clip"; continue; }
  cp "$src" "$DATA/Documents/$clip"
  rm -f "${DATA:?}/Documents/AutoRun/${clip:?}.summary.json"
  xcrun simctl terminate booted $BUNDLE 2>/dev/null || true
  xcrun simctl launch booted $BUNDLE -SwimLabAutoRun "$clip" >/dev/null
  waited=0
  until [ -f "$DATA/Documents/AutoRun/$clip.summary.json" ]; do
    sleep 2; waited=$((waited + 2))
    [ $waited -lt 1800 ] || { echo "$clip: timed out"; break; }
  done
  sleep 2
  xcrun simctl io booted screenshot "$OUT/$clip.png" >/dev/null 2>&1
  cp "$DATA/Documents/AutoRun/$clip.summary.json" "$OUT/" 2>/dev/null || true
  cp "$DATA/Documents/AutoRun/$clip.json" "$OUT/" 2>/dev/null || true
  rm -f "${DATA:?}/Documents/${clip:?}"
  python3 -c "
import json,sys
d=json.load(open(sys.argv[1]))
print(d.get('clip'), d.get('error') or (d['strokeCount'], 'warned' if d['warned'] else 'ok', d['regime'], d['frames'], 'frames', round(d['trackingSeconds'],1), 's'))" "$OUT/$clip.summary.json"
done
