import AVFoundation
import CoreImage
import CoreVideo
import MediaPipeTasksVision
import UIKit

enum MediaPipePoseExtractorError: LocalizedError {
    case modelNotBundled
    case landmarkerCreationFailed(Error)
    case missingVideoTrack
    case readerCreationFailed
    case outputCreationFailed
    case cannotRead

    var errorDescription: String? {
        switch self {
        case .modelNotBundled:
            "pose_landmarker_full.task is missing from the app bundle. Add it to the SwimLab target's Copy Bundle Resources."
        case .landmarkerCreationFailed(let error):
            "Could not create the MediaPipe PoseLandmarker: \(error.localizedDescription)"
        case .missingVideoTrack:
            "The selected asset does not contain a video track."
        case .readerCreationFailed:
            "Could not create an AVAssetReader for the selected video."
        case .outputCreationFailed:
            "Could not create a video frame output."
        case .cannotRead:
            "The asset reader could not start reading frames."
        }
    }
}

/// Pose extraction via MediaPipe Tasks Vision.
///
/// Replaces the Vision-framework path, which failed the Phase 1 gate on
/// `ben.MOV` (40% pose detection vs MediaPipe's 83% on the identical clip —
/// see docs/05-findings-log.md, 2026-08-22). Using the same model family as
/// the Phase 0 Python prototype also means `visibility` carries the same
/// semantics, so `visionConfidenceThreshold` (0.5) and the golden fixtures in
/// phase0/fixtures/ stay directly comparable instead of needing a fresh
/// calibration.
struct MediaPipePoseExtractor {
    /// Cap on the video's SHORT side — "720p" means 720 lines, so a 1080p
    /// landscape clip decodes at 1280x720.
    private let maxDecodeShortSide = 720

    /// MediaPipe Pose returns 33 landmarks; these are the 9 the pipeline uses.
    /// Indices match KEPT_LANDMARKS in phase0/validate_pose.py.
    private static let keptLandmarks: [(LandmarkName, Int)] = [
        (.nose, 0),
        (.leftShoulder, 11), (.rightShoulder, 12),
        (.leftElbow, 13), (.rightElbow, 14),
        (.leftWrist, 15), (.rightWrist, 16),
        (.leftHip, 23), (.rightHip, 24)
    ]

    func extract(
        from url: URL,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> PoseExtractionResult {
        guard let modelPath = Bundle.main.path(forResource: "pose_landmarker_full", ofType: "task") else {
            throw MediaPipePoseExtractorError.modelNotBundled
        }

        let options = PoseLandmarkerOptions()
        options.baseOptions.modelAssetPath = modelPath
        options.runningMode = .video
        options.numPoses = 1
        // Matched to the Python prototype's PoseLandmarkerOptions so the two
        // implementations stay comparable frame for frame.
        options.minPoseDetectionConfidence = 0.5
        options.minPosePresenceConfidence = 0.5
        options.minTrackingConfidence = 0.5

        let landmarker: PoseLandmarker
        do {
            landmarker = try PoseLandmarker(options: options)
        } catch {
            throw MediaPipePoseExtractorError.landmarkerCreationFailed(error)
        }

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw MediaPipePoseExtractorError.missingVideoTrack }

        let naturalSize = try await track.load(.naturalSize)
        let nominalFrameRate = try await track.load(.nominalFrameRate)
        let duration = try await asset.load(.duration)
        let transform = try await track.load(.preferredTransform)
        let fps = Double(nominalFrameRate > 0 ? nominalFrameRate : 30)
        let totalFrames = max(1, Int((duration.seconds * fps).rounded()))
        let outputSize = scaledSize(for: naturalSize.applying(transform), maxShortSide: maxDecodeShortSide)

        guard let reader = try? AVAssetReader(asset: asset) else {
            throw MediaPipePoseExtractorError.readerCreationFailed
        }

        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outputSize.width,
            kCVPixelBufferHeightKey as String: outputSize.height
        ]

        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        // MediaPipe holds the buffer while it runs, so the reader must not
        // recycle the underlying memory out from under it.
        output.alwaysCopiesSampleData = true
        guard reader.canAdd(output) else { throw MediaPipePoseExtractorError.outputCreationFailed }
        reader.add(output)
        guard reader.startReading() else { throw MediaPipePoseExtractorError.cannotRead }

        let orientation = UIImage.Orientation(transform)
        var frames: [LandmarkFrame] = []
        frames.reserveCapacity(totalFrames)

        var processed = 0
        var lastTimestamp = -1
        while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sample)
            let tMS = Int((presentationTime.seconds * 1000).rounded())
            // VIDEO mode requires strictly increasing timestamps; duplicate
            // presentation times would otherwise abort the graph.
            let stamp = max(lastTimestamp + 1, tMS)
            lastTimestamp = stamp

            var landmarks: [LandmarkName: PoseLandmark]?
            if let image = try? MPImage(pixelBuffer: pixelBuffer, orientation: orientation),
               let result = try? landmarker.detect(videoFrame: image, timestampInMilliseconds: stamp),
               let pose = result.landmarks.first {
                landmarks = Self.landmarks(from: pose)
            }
            frames.append(LandmarkFrame(tMS: stamp, landmarks: landmarks))

            processed += 1
            progress(processed, totalFrames)
        }

        if reader.status == .failed {
            throw reader.error ?? MediaPipePoseExtractorError.cannotRead
        }

        // Raw model output is the canonical export/AnalysisEngine contract so
        // production and the uncorrected Python fixtures exercise the same
        // input distribution. Continuity correction exists only for playback.
        let sortedFrames = frames.sorted { $0.tMS < $1.tMS }
        let displayFrames = LandmarkCorrection.unswapArmLabels(sortedFrames)
        return PoseExtractionResult(
            videoName: url.lastPathComponent,
            fps: fps,
            width: outputSize.width,
            height: outputSize.height,
            frames: sortedFrames,
            displayFrames: displayFrames
        )
    }

    private func scaledSize(for transformedSize: CGSize, maxShortSide: Int) -> (width: Int, height: Int) {
        let rawWidth = abs(transformedSize.width)
        let rawHeight = abs(transformedSize.height)
        guard rawWidth > 0, rawHeight > 0 else {
            return (maxShortSide, maxShortSide)
        }

        let scale = min(1.0, Double(maxShortSide) / Double(min(rawWidth, rawHeight)))
        let width = max(1, Int((Double(rawWidth) * scale).rounded()))
        let height = max(1, Int((Double(rawHeight) * scale).rounded()))
        return (width, height)
    }

    /// MediaPipe already reports normalized coordinates with a top-left origin,
    /// so unlike Vision there is no y-flip here.
    private static func landmarks(from pose: [NormalizedLandmark]) -> [LandmarkName: PoseLandmark] {
        var landmarks: [LandmarkName: PoseLandmark] = [:]
        for (name, index) in keptLandmarks where index < pose.count {
            let point = pose[index]
            landmarks[name] = PoseLandmark(
                x: rounded(Double(point.x)),
                y: rounded(Double(point.y)),
                visibility: point.visibility?.floatValue ?? 0
            )
        }
        return landmarks
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 100_000).rounded() / 100_000
    }
}

private extension UIImage.Orientation {
    init(_ transform: CGAffineTransform) {
        switch (transform.a, transform.b, transform.c, transform.d) {
        case (0, 1, -1, 0):
            self = .right
        case (0, -1, 1, 0):
            self = .left
        case (-1, 0, 0, -1):
            self = .down
        default:
            self = .up
        }
    }
}
