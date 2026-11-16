import AnalysisEngine
import Foundation

typealias LandmarkName = AnalysisEngine.LandmarkName
typealias PoseLandmark = AnalysisEngine.PoseLandmark
typealias LandmarkFrame = AnalysisEngine.LandmarkFrame

/// What tracking produces: raw MediaPipe frames on the 25 fps grid, in the
/// video's display orientation. The same values go to the analysis, the
/// overlay and the export.
struct PoseExtractionResult: Sendable {
    let videoName: String
    let fps: Double
    let width: Int
    let height: Int
    let durationS: Double
    let frames: [LandmarkFrame]

    /// The frame nearest a playback time, as the web app's `frameAt` picks it.
    func frame(at time: TimeInterval) -> LandmarkFrame? {
        guard let first = frames.first, let last = frames.last else { return nil }
        let targetMS = Int((time * 1000 + 0.5).rounded(.down))
        if targetMS <= first.tMS { return first }
        if targetMS >= last.tMS { return last }
        // Frames are sorted by time, so the nearest is one of the two around
        // the target. Ties go to the earlier frame, as a first-wins scan does.
        var low = 0
        var high = frames.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if frames[mid].tMS <= targetMS { low = mid } else { high = mid }
        }
        return targetMS - frames[low].tMS <= frames[high].tMS - targetMS ? frames[low] : frames[high]
    }
}
