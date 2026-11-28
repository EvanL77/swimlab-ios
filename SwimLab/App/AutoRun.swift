#if DEBUG
import AnalysisEngine
import Foundation

/// Debug-only: runs a clip through the app without the picker, for scoring
/// the hand-labelled clips in the Simulator.
///
///     xcrun simctl launch booted LyonsLLC.SwimLabAI -SwimLabAutoRun ben.MOV
///
/// The clip is read from the app's Documents folder and goes through the same
/// session, extractor and engine as a picked video. When tracking finishes,
/// `Documents/AutoRun/<clip>.summary.json` holds the figures the web
/// `test/evaluate.mjs` table prints and `Documents/AutoRun/<clip>.json` the
/// exported landmarks. The result stays on screen.
@MainActor
enum AutoRun {
    static func runIfRequested(session: SwimSession) async {
        ExtractionProbe.runIfRequested()
        guard let clip = UserDefaults.standard.string(forKey: "SwimLabAutoRun"), !clip.isEmpty else { return }
        let manager = FileManager.default
        let documents = manager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let output = documents.appendingPathComponent("AutoRun", isDirectory: true)
        try? manager.createDirectory(at: output, withIntermediateDirectories: true)
        let summaryURL = output.appendingPathComponent("\(clip).summary.json")
        try? manager.removeItem(at: summaryURL)

        func finish(_ summary: [String: Any]) {
            let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
            try? data?.write(to: summaryURL, options: .atomic)
        }

        do {
            let picked = try PickedVideo.copyToTemporaryStorage(from: documents.appendingPathComponent(clip))
            await session.setVideo(picked)
            let started = Date()
            session.analyze()
            while session.isTracking { try await Task.sleep(for: .milliseconds(100)) }
            guard let analysis = session.analysis, let strokes = session.strokes else {
                finish(["clip": clip, "error": session.trackingError ?? session.errorMessage ?? "no result"])
                return
            }
            let base = analysis.base
            let frames = analysis.extraction.frames
            if let exportURL = session.exportURL {
                let copy = output.appendingPathComponent("\(clip).json")
                try? manager.removeItem(at: copy)
                try manager.copyItem(at: exportURL, to: copy)
            }
            finish([
                "clip": clip,
                "strokeCount": strokes.strokeCount,
                "warned": session.isWarned,
                "regime": base.cycleRegime ? "cycle x2" : "stroke",
                "rateSpm": strokes.rateSpm as Any? ?? NSNull(),
                "strokeIntervalS": strokes.strokeIntervalS as Any? ?? NSNull(),
                "posePctClip": 100.0 * Double(frames.filter { $0.landmarks != nil }.count) / Double(frames.count),
                "posePct": base.tracking.posePct,
                "bestWristPct": base.tracking.bestWristPct,
                "bestWristGapS": base.tracking.bestWristGapS,
                "trackingOK": base.tracking.ok,
                "periodic": base.periodic,
                "rhythm": base.periodicityStrength,
                "flags": session.flags.count,
                "frames": frames.count,
                "width": analysis.extraction.width,
                "height": analysis.extraction.height,
                "durationS": analysis.extraction.durationS,
                "trackingSeconds": Date().timeIntervalSince(started),
            ])
        } catch {
            finish(["clip": clip, "error": error.localizedDescription])
        }
    }
}
#endif
