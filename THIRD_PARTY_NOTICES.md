# Third-party notices

SwimLab's own code is under the MIT License (see `LICENSE`). It uses the
following third-party components, which keep their own licenses.

## MediaPipe Pose Landmarker model

`SwimLab/Resources/pose_landmarker_full.task` is Google's MediaPipe Pose
Landmarker (full, float16), bundled unmodified so the app works offline.

- Source: <https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker>
- License: Apache License 2.0. The full text is in
  [`third_party/mediapipe/LICENSE`](third_party/mediapipe/LICENSE), copied
  unchanged from the license file Google ships with MediaPipe.
- Copyright Google LLC

## MediaPipe Tasks for iOS

`MediaPipeTasksVision` and `MediaPipeTasksCommon` 1.0.1, installed with
CocoaPods (`Podfile`) and not stored in this repository.

- Source: <https://github.com/google-ai-edge/mediapipe>
- License: Apache License 2.0, same text as above
  ([`third_party/mediapipe/LICENSE`](third_party/mediapipe/LICENSE)). That file
  ends with an additional notice for code under
  `tasks/cc/text/language_detector/`, which ships in the same libraries.
- Copyright Google LLC
