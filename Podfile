# MediaPipe Tasks Vision is distributed only via CocoaPods — Swift Package
# Manager support is still an open request upstream (google-ai-edge/mediapipe#5464).
# Adopting it is the spec change signed off on 2026-08-22, after Vision failed
# the Phase 1 gate (docs/05-findings-log.md).
#
# NOTE: once pods are installed, open SwimLab.xcworkspace — NOT the .xcodeproj.

platform :ios, '17.0'

target 'SwimLab' do
  use_frameworks!

  # Pinned to the version of @mediapipe/tasks-vision the web app loads, so
  # both apps run the same tracker (see PLAN.md section 5).
  pod 'MediaPipeTasksVision', '1.0.1'
end
