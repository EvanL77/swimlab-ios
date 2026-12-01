#!/bin/sh
# Builds SwimLab for the Simulator and prints only errors, warnings in app code, and the verdict.
cd "$(dirname "$0")"
log=$(mktemp)
trap 'rm -f "$log"' EXIT
if xcodebuild -workspace SwimLab.xcworkspace -scheme SwimLab -configuration Debug \
  -destination "platform=iOS Simulator,name=${SIM:-iPhone 17 Pro}" -derivedDataPath build/dd build >"$log" 2>&1; then
  status=0
else
  status=$?
fi
grep -E "^\*\* BUILD|: error:|: warning: " "$log" | grep -v "/Pods/" | sed "s#$PWD/##" | sort -u | cut -c1-280 || true
exit "$status"
