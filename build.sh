#!/bin/sh
# Builds SwimLab for the Simulator and prints only errors, warnings in app code, and the verdict.
cd "$(dirname "$0")"
xcodebuild -workspace SwimLab.xcworkspace -scheme SwimLab -configuration Debug \
  -destination "platform=iOS Simulator,name=${SIM:-iPhone 17 Pro}" -derivedDataPath build/dd build 2>&1 \
  | grep -E "^\*\* BUILD|: error:|: warning: " | grep -v "/Pods/" | sed "s#$PWD/##" | sort -u | cut -c1-280
