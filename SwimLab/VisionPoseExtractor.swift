import AVFoundation
import CoreImage
import ImageIO
import Vision

enum VisionPoseExtractorError: LocalizedError {
    case bodyPoseUnavailableInSimulator
    case missingVideoTrack
    case readerCreationFailed
    case outputCreationFailed
    case cannotRead

    var errorDescription: String? {
        switch self {
        case .bodyPoseUnavailableInSimulator:
            "Vision body-pose extraction is not available in the iOS Simulator. Run this phase on a physical iPhone."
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

struct VisionPoseExtractor {
    /// Cap on the video's SHORT side — "720p" means 720 lines, so a 1080p
    /// landscape clip decodes at 1280x720 (not 720x405, which capping the long
    /// side would give and which cost ~7x the pixels Vision had to work with).
    private let maxDecodeShortSide = 720

    func extract(
        from url: URL,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> PoseExtractionResult {
        #if targetEnvironment(simulator)
        throw VisionPoseExtractorError.bodyPoseUnavailableInSimulator
        #endif

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw VisionPoseExtractorError.missingVideoTrack }

        let naturalSize = try await track.load(.naturalSize)
        let nominalFrameRate = try await track.load(.nominalFrameRate)
        let duration = try await asset.load(.duration)
        let transform = try await track.load(.preferredTransform)
        let fps = Double(nominalFrameRate > 0 ? nominalFrameRate : 30)
        let totalFrames = max(1, Int((duration.seconds * fps).rounded()))
        let outputSize = scaledSize(for: naturalSize.applying(transform), maxShortSide: maxDecodeShortSide)

        guard let reader = try? AVAssetReader(asset: asset) else {
            throw VisionPoseExtractorError.readerCreationFailed
        }

        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outputSize.width,
            kCVPixelBufferHeightKey as String: outputSize.height
        ]

        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw VisionPoseExtractorError.outputCreationFailed }
        reader.add(output)
        guard reader.startReading() else { throw VisionPoseExtractorError.cannotRead }

        let orientation = CGImagePropertyOrientation(transform)
        let request = VNDetectHumanBodyPoseRequest()
        var frames: [LandmarkFrame] = []
        frames.reserveCapacity(totalFrames)

        var processed = 0
        var lastTimestamp = -1
        while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sample)
            let tMS = Int((presentationTime.seconds * 1000).rounded())
            let stamp = max(lastTimestamp + 1, tMS)
            lastTimestamp = stamp
            let handler = VNImageRequestHandler(
                cvPixelBuffer: pixelBuffer,
                orientation: orientation,
                options: [:]
            )

            try handler.perform([request])
            let observation = request.results?.first
            let landmarks = try observation.map(Self.landmarks(from:))
            frames.append(LandmarkFrame(tMS: stamp, landmarks: landmarks))

            processed += 1
            progress(processed, totalFrames)
        }

        if reader.status == .failed {
            throw reader.error ?? VisionPoseExtractorError.cannotRead
        }

        let sortedFrames = frames.sorted { $0.tMS < $1.tMS }
        return PoseExtractionResult(
            videoName: url.lastPathComponent,
            fps: fps,
            width: outputSize.width,
            height: outputSize.height,
            frames: sortedFrames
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

    private static func landmarks(from observation: VNHumanBodyPoseObservation) throws -> [LandmarkName: PoseLandmark] {
        let points = try observation.recognizedPoints(.all)
        var landmarks: [LandmarkName: PoseLandmark] = [:]

        func add(_ landmark: LandmarkName, _ key: VNHumanBodyPoseObservation.JointName) {
            guard let point = points[key] else { return }
            landmarks[landmark] = PoseLandmark(
                x: rounded(Double(point.location.x)),
                y: rounded(1.0 - Double(point.location.y)),
                visibility: point.confidence
            )
        }

        add(.nose, .nose)
        add(.leftShoulder, .leftShoulder)
        add(.rightShoulder, .rightShoulder)
        add(.leftElbow, .leftElbow)
        add(.rightElbow, .rightElbow)
        add(.leftWrist, .leftWrist)
        add(.rightWrist, .rightWrist)
        add(.leftHip, .leftHip)
        add(.rightHip, .rightHip)

        return landmarks
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 100_000).rounded() / 100_000
    }
}

private extension CGImagePropertyOrientation {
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
