import AnalysisEngine
import Foundation

/// What the live block under the timeline shows at a playhead time. A pure
/// function of the time and the current strokes, so the figures are the same
/// whether the video got there by playing, by scrubbing backward or by a jump
/// from the chart. The count, current rate and swim time are the engine's
/// `LiveMetrics`; the running average and last interval are derived here from
/// the stroke times the engine counted.
struct LiveFigures: Equatable {
    enum Phase: Equatable {
        /// Before the first counted stroke.
        case before
        case swimming
        /// Past the end of the active swim: the figures settle on the
        /// whole-swim values, as on the web.
        case final
    }

    let phase: Phase
    let strokeCount: Int
    let totalStrokes: Int
    /// Over the last few strokes (`LiveMetrics.rateSpm`).
    let rateSpm: Double?
    /// Average rate from the first stroke to the playhead, leaving out
    /// intervals that span a tracking gap, as the live rate does. Once the
    /// swim is over it is the clip's average, so the two never disagree.
    let averageRateSpm: Double?
    /// Between the two most recent strokes before the playhead.
    let lastIntervalS: Double?
    let swimTimeS: Double

    static func at(timeMS: Double, strokes: StrokeSet) -> LiveFigures {
        let live = LiveMetrics.at(timeMS: timeMS, strokes: strokes)
        let times = strokes.strokeTimesMS
        let count = live.strokeCount

        var lastInterval: Double?
        if count >= 2 {
            lastInterval = (times[count - 1] - times[count - 2]) / 1000
        }

        var average: Double?
        if live.final {
            average = nonZero(strokes.rateSpm)
        } else if count >= 2 {
            let gapS = nonZero(strokes.strokeIntervalS).map { 2 * $0 }
            var sum = 0.0
            var kept = 0
            for i in 1..<count {
                let interval = (times[i] - times[i - 1]) / 1000
                if let gapS, interval >= gapS { continue }
                sum += interval
                kept += 1
            }
            if kept > 0, sum > 0 { average = 60 / (sum / Double(kept)) }
        }

        let phase: Phase = live.final ? .final : count == 0 ? .before : .swimming
        return LiveFigures(
            phase: phase,
            strokeCount: count,
            totalStrokes: strokes.strokeCount,
            rateSpm: nonZero(live.rateSpm),
            averageRateSpm: average,
            lastIntervalS: lastInterval,
            swimTimeS: live.swimTimeS
        )
    }

    /// The rate-chart point the playhead is on: the latest at or before it,
    /// or none before the first.
    static func currentRatePoint(timeMS: Double, in series: StrokeRateSeries) -> Int? {
        var found: Int?
        for (index, point) in series.points.enumerated() {
            guard point.tMS <= timeMS else { break }
            found = index
        }
        return found
    }

    private static func nonZero(_ value: Double?) -> Double? {
        guard let value, value != 0, value.isFinite else { return nil }
        return value
    }
}

extension LiveFigures {
    /// What VoiceOver reads for the live figures: the count and rate first,
    /// in words, then the rest.
    func spokenSummary(review: SwimSession.ReviewStatus) -> String {
        var parts = ["\(strokeCount) of \(totalStrokes) strokes"]
        switch review {
        case .none: break
        case .open(let count): parts.append("\(count) unchecked")
        case .reviewed: parts.append("reviewed")
        }
        parts.append(rateSpm.map { "\(Format.fixed($0, 0)) strokes per minute" } ?? "no stroke rate yet")
        if let averageRateSpm { parts.append("average \(Format.fixed(averageRateSpm, 0))") }
        if let lastIntervalS { parts.append("last stroke \(Format.fixed(lastIntervalS, 2)) seconds") }
        parts.append("swim time \(Format.clock(swimTimeS, rounded: phase == .final))")
        if phase == .final { parts.append("final") }
        return parts.joined(separator: ", ")
    }
}

/// How far to trust the tracking behind a count, for the dot in the navigation
/// bar. Decided by the engine's tracking gate and rhythm check only, never by
/// the swimmer's corrections.
enum TrackingQuality: Equatable {
    case good
    /// Tracking passed the gate, but the rhythm was weak or too few strokes
    /// were found to measure a rate.
    case uncertain
    /// Tracking missed the gate, so strokes inside the gaps were never seen.
    case poor

    init(_ base: StrokeAnalysisResult) {
        if !base.tracking.ok {
            self = .poor
        } else if !base.periodic || base.strokes.events.count < 3 {
            self = .uncertain
        } else {
            self = .good
        }
    }

    var label: String {
        switch self {
        case .good: "Tracking good"
        case .uncertain: "Rhythm weak"
        case .poor: "Tracking patchy"
        }
    }

    /// The one line shown above the chart when the count is in doubt.
    var warning: String? {
        switch self {
        case .good: nil
        case .uncertain: "The stroke rhythm was weak, so the count is less certain."
        case .poor: "Tracking was patchy; the count may be off."
        }
    }
}
