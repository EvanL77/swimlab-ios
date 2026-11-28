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

  # The unit tests run inside the app and import it, so they need the pod's
  # search paths but not a second copy of the frameworks.
  target 'SwimLabTests' do
    inherit! :search_paths
  end
end

# MediaPipeTasksCommon adds a -force_load of its graph library to every target
# that sees it, the test bundle included. Linked twice (app and tests), its
# absl registrations collide and the app aborts at launch under test. The
# tests run inside the app, which already has the library.
post_install do |installer|
  Dir.glob('Pods/Target Support Files/Pods-SwimLabTests/*.xcconfig').each do |path|
    lines = File.readlines(path).reject { |line| line.include?('-force_load') }
    File.write(path, lines.join)
  end
end
