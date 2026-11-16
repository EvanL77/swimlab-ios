import AnalysisEngine
import CoreGraphics
import Foundation

let visionConfidenceThreshold = AnalysisConfiguration.phase0.visibilityThreshold

typealias LandmarkName = AnalysisEngine.LandmarkName
typealias PoseLandmark = AnalysisEngine.PoseLandmark
typealias LandmarkFrame = AnalysisEngine.LandmarkFrame

extension AnalysisEngine.PoseLandmark {
    var point: CGPoint {
        CGPoint(x: x, y: y)
    }
}

struct WristQuality {
    let trackedPercent: Double
    let longestGapSeconds: Double
}

struct TrackingQualityReport {
    let poseDetectedPercent: Double
    let leftWrist: WristQuality
    let rightWrist: WristQuality
}

struct PoseExtractionResult {
    let videoName: String
    let fps: Double
    let width: Int
    let height: Int
    /// Canonical raw MediaPipe frames used by export and AnalysisEngine.
    let frames: [LandmarkFrame]
    /// Optional display-only continuity correction. Never exported or analyzed.
    private let displayFrames: [LandmarkFrame]

    init(
        videoName: String,
        fps: Double,
        width: Int,
        height: Int,
        frames: [LandmarkFrame],
        displayFrames: [LandmarkFrame]? = nil
    ) {
        self.videoName = videoName
        self.fps = fps
        self.width = width
        self.height = height
        self.frames = frames
        self.displayFrames = displayFrames ?? frames
    }

    var qualityReport: TrackingQualityReport {
        TrackingQualityReport.make(frames: frames, fps: fps)
    }

    func frame(at time: TimeInterval) -> LandmarkFrame? {
        guard !frames.isEmpty else { return nil }
        let targetMS = Int((time * 1000).rounded())
        return frames.min { abs($0.tMS - targetMS) < abs($1.tMS - targetMS) }
    }

    /// Nearest frame, but falling back to the most recent frame that actually
    /// had a pose when the nearest one didn't — capped at `maxHoldSeconds`.
    ///
    /// Without this the overlay blinks off entirely on every no-pose frame. On
    /// `ben.MOV` that is 19 separate blink-outs in 11 seconds (median 67 ms),
    /// *all* of them shorter than the 0.5 s the analysis pipeline happily
    /// interpolates across. The data isn't missing in any meaningful sense —
    /// only the overlay was treating it as missing.
    func displayFrame(at time: TimeInterval, maxHoldSeconds: Double = 0.5) -> LandmarkFrame? {
        guard !displayFrames.isEmpty else { return nil }
        let targetMS = Int((time * 1000).rounded())

        var bestIndex = 0
        var bestDelta = Int.max
        for (index, frame) in displayFrames.enumerated() {
            let delta = abs(frame.tMS - targetMS)
            if delta < bestDelta {
                bestDelta = delta
                bestIndex = index
            }
        }

        if displayFrames[bestIndex].landmarks != nil { return displayFrames[bestIndex] }

        let holdMS = Int(maxHoldSeconds * 1000)
        var index = bestIndex - 1
        while index >= 0 {
            let frame = displayFrames[index]
            if targetMS - frame.tMS > holdMS { break }
            if frame.landmarks != nil { return frame }
            index -= 1
        }
        return displayFrames[bestIndex]
    }
}

extension TrackingQualityReport {
    static func make(frames: [LandmarkFrame], fps: Double) -> TrackingQualityReport {
        let poseFrames = frames.filter { $0.landmarks != nil }.count
        let posePercent = Double(poseFrames) * 100.0 / Double(max(frames.count, 1))

        return TrackingQualityReport(
            poseDetectedPercent: posePercent,
            leftWrist: wristQuality(.leftWrist, frames: frames, fps: fps, poseFrames: poseFrames),
            rightWrist: wristQuality(.rightWrist, frames: frames, fps: fps, poseFrames: poseFrames)
        )
    }

    /// `poseFrames` is the denominator: wrist availability is reported as a
    /// share of frames where a pose was detected at all, because that is how
    /// the Phase 0 gate criteria and every fixture number are stated. Dividing
    /// by the full frame count instead conflates "the model lost the swimmer"
    /// with "the model found the swimmer but not this wrist", and understates
    /// the app by a factor of 1/poseRate (~1.2x on ben, ~1.9x on jcc_v2).
    private static func wristQuality(_ wrist: LandmarkName, frames: [LandmarkFrame], fps: Double, poseFrames: Int) -> WristQuality {
        let tracked = frames.map { frame -> Bool in
            guard let landmark = frame.landmarks?[wrist] else { return false }
            return landmark.visibility > visionConfidenceThreshold
        }

        let trackedCount = tracked.filter { $0 }.count
        let trackedPercent = Double(trackedCount) * 100.0 / Double(max(poseFrames, 1))

        var longestGap = 0
        var currentGap = 0
        for isTracked in tracked {
            if isTracked {
                currentGap = 0
            } else {
                currentGap += 1
                longestGap = max(longestGap, currentGap)
            }
        }

        return WristQuality(
            trackedPercent: trackedPercent,
            longestGapSeconds: Double(longestGap) / max(fps, 1)
        )
    }
}
