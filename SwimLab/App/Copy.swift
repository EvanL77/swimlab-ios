import AnalysisEngine
import Foundation

/// Notes and warnings, worded as on the web app and shown under its conditions
/// (`showStrokes`, `showRate` and `showReport` in swimlab-web index.html).
enum Copy {
    /// The line under the result saying how the count was made. Warnings
    /// about tracking and rhythm are not repeated here: the line above the
    /// tabs and the tracking dot carry them.
    static func countNote(strokes: StrokeSet) -> String {
        // Counting convention: every hand entry is one stroke, both arms.
        var notes = ["Each hand entry counts as one stroke."]
        if strokes.edited {
            notes.append("The count includes your corrections.")
        } else if strokes.cycleRegime {
            notes.append("Only one arm was tracked cleanly, so each full arm cycle counts as 2 strokes.")
        }
        return notes.joined(separator: " ")
    }

    static func rateNote(strokes: StrokeSet) -> String? {
        guard strokes.cycleRegime, !strokes.edited else { return nil }
        return "Each point on the chart is a full arm cycle."
    }

    /// Which of the tracking gate's checks failed, if any.
    static func trackingWarning(_ tracking: TrackingReport) -> String? {
        var missed: [String] = []
        if tracking.posePct < TrackingGate.minPosePct {
            missed.append("The swimmer was found in only \(Format.fixed(tracking.posePct, 0))% of the swim.")
        }
        if tracking.bestWristPct < TrackingGate.minBestWristPct {
            missed.append("The clearest wrist was tracked in only \(Format.fixed(tracking.bestWristPct, 0))% of frames with the swimmer.")
        }
        if tracking.bestWristGapS > TrackingGate.maxBestWristGapS {
            missed.append("The clearest wrist dropped out for up to \(Format.fixed(tracking.bestWristGapS, 1)) s at a time.")
        }
        return missed.isEmpty ? nil : missed.joined(separator: " ")
    }

    static func trackingNote(_ result: StrokeAnalysisResult) -> String {
        let start = Format.fixed(Double(result.activeWindowStartMS) / 1000, 1)
        let end = Format.fixed(Double(result.activeWindowEndMS) / 1000, 1)
        return "Measured over the active swim, \(start)–\(end) s. "
            + "Wrist figures are the share of pose frames where that wrist, and the torso it is measured against, were clear enough to use."
    }

    // Review. Each doubtful spot is described in a line, and the answers are
    // statements about what the swimmer did, not edit commands.

    static func question(_ flag: StrokeFlag) -> String {
        switch flag.kind {
        case .gap:
            "A long gap between strokes. Tracking may have missed \(flag.missing == 1 ? "one" : "some")."
        case .weak:
            "This stroke was faint in the tracking."
        case .short:
            "Two strokes very close together."
        }
    }

    /// The answer that changes the count for a gap, and keeps it for the
    /// other kinds.
    static func yes(_ flag: StrokeFlag) -> String {
        switch flag.kind {
        case .gap: flag.missing == 1 ? "One was missed" : "\(flag.missing) were missed"
        case .weak: "It's a stroke"
        case .short: "There are two"
        }
    }

    static func no(_ flag: StrokeFlag) -> String {
        switch flag.kind {
        case .gap: "None were missed"
        case .weak: "It's not a stroke"
        case .short: "It's only one"
        }
    }
}
