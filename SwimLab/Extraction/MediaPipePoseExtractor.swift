import AVFoundation
import CoreVideo
import MediaPipeTasksVision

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

/// Pose extraction via MediaPipe Tasks Vision, sampled the way the web app
/// samples (`SwimLabTracking.extractFrames` in swimlab-web index.html) so the
/// two apps give the same numbers on the same video:
///
/// - a fixed 25 fps grid, whatever the clip's own rate: step `i` is at
///   `t = min(i / 25, duration)` for `i < ceil(duration * 25)`, stamped
///   `round(t * 1000)` ms
/// - the frame used is the one a Chromium `<video>` presents after seeking to
///   `t`, which was measured with `requestVideoFrameCallback` on the labelled
///   clips: the latest frame whose time in whole microseconds is at or before
///   `t` truncated to microseconds, on the browser's timeline (see
///   `startsWithPartialFrame`)
/// - frames decoded at full resolution, with no downscaling, and converted
///   to RGB the way the browser converts them (`BrowserFrameConverter`)
///
/// All of this exists so results stay comparable with the hand-labelled web
/// clips; do not change it here without changing the web app first.
struct MediaPipePoseExtractor {
    /// The web app's `SAMPLE_FPS`.
    static let sampleFPS = 25.0

    /// MediaPipe Pose returns 33 landmarks; these are the 9 the pipeline uses.
    /// Indices match `LANDMARK_INDEX` in the web app.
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

        // The web app creates its landmarker with numPoses 1 and the default
        // confidences, which are 0.5 each.
        let options = PoseLandmarkerOptions()
        options.baseOptions.modelAssetPath = modelPath
        options.runningMode = .video
        #if DEBUG
        // Diagnostic only: -SwimLabStateless YES tracks every frame as a still.
        let stateless = UserDefaults.standard.bool(forKey: "SwimLabStateless")
        if stateless { options.runningMode = .image }
        #endif
        options.numPoses = 1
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
        // A browser's video duration covers the longest track, which can run
        // a little past the movie header's figure (an audio track that
        // outlasts the picture). The grid has to span the same length.
        var duration = try await asset.load(.duration).seconds
        for other in try await asset.load(.tracks) {
            let end = try await other.load(.timeRange).end.seconds
            if end.isFinite { duration = max(duration, end) }
        }
        let transform = try await track.load(.preferredTransform)
        let displaySize = naturalSize.applying(transform)
        let width = Int(abs(displaySize.width).rounded())
        let height = Int(abs(displaySize.height).rounded())
        guard duration.isFinite, duration > 0 else { throw MediaPipePoseExtractorError.cannotRead }

        guard let reader = try? AVAssetReader(asset: asset) else {
            throw MediaPipePoseExtractorError.readerCreationFailed
        }

        // The converter decides what to ask the decoder for, and turns each
        // frame into the upright RGB picture the browser would show.
        let converter = try await BrowserFrameConverter(track: track)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: converter.readerOutputSettings)
        // A frame is held across reads (and by MediaPipe while it runs), so
        // the reader must not recycle its memory.
        output.alwaysCopiesSampleData = true
        guard reader.canAdd(output) else { throw MediaPipePoseExtractorError.outputCreationFailed }
        reader.add(output)
        guard reader.startReading() else { throw MediaPipePoseExtractorError.cannotRead }

        // Frame times on the browser's timeline, in whole microseconds as
        // Chromium keeps them: zero at the first frame it shows.
        var skipPartialFrame = try await Self.startsWithPartialFrame(track)
        var origin: CMTime?
        func nextFrame() -> (buffer: CVPixelBuffer, micros: Int64)? {
            while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                if skipPartialFrame {
                    skipPartialFrame = false
                    continue
                }
                let time = CMSampleBufferGetPresentationTimeStamp(sample)
                if origin == nil { origin = time }
                let sinceOrigin = CMTimeConvertScale(time - origin!, timescale: 1_000_000, method: .roundHalfAwayFromZero)
                return (buffer, sinceOrigin.value)
            }
            return nil
        }

        let dt = 1.0 / Self.sampleFPS
        let totalSteps = max(1, Int((duration / dt).rounded(.up)))
        var frames: [LandmarkFrame] = []
        frames.reserveCapacity(totalSteps)

        // Decoded frames arrive in presentation order. `upcoming` is one
        // frame of lookahead; `shown` is the frame on screen at the grid time.
        var upcoming = nextFrame()
        var shown: CVPixelBuffer?
        var picture: CVPixelBuffer?
        for step in 0..<totalSteps {
            try Task.checkCancellation()
            let t = min(Double(step) * dt, duration)
            // Chromium turns the seek time into microseconds by truncation,
            // so 8.2 s (8199999.99… µs as a double) lands just before a frame
            // stamped 8200000.
            let seekMicros = Int64((t * 1_000_000).rounded(.towardZero))
            while let candidate = upcoming, shown == nil || candidate.micros <= seekMicros {
                shown = candidate.buffer
                picture = nil
                upcoming = nextFrame()
            }
            if picture == nil, let shown {
                guard let converted = converter.uprightBGRA(from: shown) else {
                    throw MediaPipePoseExtractorError.cannotRead
                }
                picture = converted
            }

            let tMS = Int((t * 1000 + 0.5).rounded(.down))
            #if DEBUG
            if let picture { DebugDump.write(picture, step: step) }
            #endif
            var landmarks: [LandmarkName: PoseLandmark]?
            if let picture {
                let image = try MPImage(pixelBuffer: picture)
                #if DEBUG
                let result = stateless
                    ? try landmarker.detect(image: image)
                    : try landmarker.detect(videoFrame: image, timestampInMilliseconds: tMS)
                #else
                let result = try landmarker.detect(videoFrame: image, timestampInMilliseconds: tMS)
                #endif
                if let pose = result.landmarks.first {
                    landmarks = Self.landmarks(from: pose)
                }
            }
            frames.append(LandmarkFrame(tMS: tMS, landmarks: landmarks))
            progress(step + 1, totalSteps)
        }

        if reader.status == .failed {
            throw reader.error ?? MediaPipePoseExtractorError.cannotRead
        }
        reader.cancelReading()

        return PoseExtractionResult(
            videoName: url.lastPathComponent,
            fps: Self.sampleFPS,
            width: width,
            height: height,
            durationS: duration,
            frames: frames
        )
    }

    /// Whether a trim starts the clip partway through a frame.
    ///
    /// Most iPhone clips are trimmed, and the cut rarely falls on a frame
    /// boundary. AVFoundation then shows the remainder of the cut frame
    /// first. Chromium drops that frame and starts its timeline at the next
    /// whole one, so every later frame is one earlier in its count and up to
    /// a frame length earlier in time. Measured against the browser with
    /// `requestVideoFrameCallback` and by comparing pixels: without this,
    /// `yt_short.mp4` and `jcc_v2.mov` hand the tracker a different frame
    /// from the web app's at every grid step.
    private static func startsWithPartialFrame(_ track: AVAssetTrack) async throws -> Bool {
        let segments = try await track.load(.segments)
        guard let first = segments.first(where: { !$0.isEmpty }) else { return false }
        let editStart = first.timeMapping.source.start
        guard let cursor = track.makeSampleCursor(presentationTimeStamp: editStart) else {
                return false
        }
        let cut = editStart - cursor.presentationTimeStamp
        // The cut is inside the frame under the edit's start, not on its edge.
        return cut.isNumeric && cut > .zero && cut < cursor.currentSampleDuration
    }

    /// MediaPipe already reports normalized coordinates with a top-left origin,
    /// so unlike Vision there is no y-flip here.
    private static func landmarks(from pose: [NormalizedLandmark]) -> [LandmarkName: PoseLandmark] {
        var landmarks: [LandmarkName: PoseLandmark] = [:]
        for (name, index) in keptLandmarks where index < pose.count {
            let point = pose[index]
            landmarks[name] = PoseLandmark(
                x: Double(point.x),
                y: Double(point.y),
                visibility: point.visibility?.floatValue ?? 0
            )
        }
        return landmarks
    }
}

#if DEBUG
/// Diagnostic only: `-SwimLabDumpSteps 1,2,3` writes the exact RGBA pixels
/// handed to MediaPipe at those grid steps to Documents/AutoRun.
enum DebugDump {
    static let steps: Set<Int> = Set(
        (UserDefaults.standard.string(forKey: "SwimLabDumpSteps") ?? "")
            .split(separator: ",").compactMap { Int($0) }
    )

    static func write(_ buffer: CVPixelBuffer, step: Int) {
        guard steps.contains(step) else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let from = y * stride + x * 4, to = (y * width + x) * 4
                bytes[to] = base[from + 2]; bytes[to + 1] = base[from + 1]; bytes[to + 2] = base[from]
            }
        }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AutoRun", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(bytes).write(to: folder.appendingPathComponent("step\(step).rgba"))
    }
}
#endif
