import Foundation

// The review layer: live metrics, stroke rate through the swim, the swimmer's
// corrections, and the spots worth a second look. Ported from the web app's
// `liveStrokeMetrics`, `strokeRateSeries`, `editStrokes` and `strokeFlags`
// (swimlab-web index.html). The web JavaScript is the oracle: the golden
// files in Tests/.../Fixtures/web are its output and these must reproduce
// them. Change the algorithm there first, regenerate, then port.

/// Number of recent stroke intervals behind the live rate and the smoothed line.
let liveRateIntervals = 3

// JavaScript treats 0 and null alike in `x ? a : b`; the web code leans on
// that for intervals, so the port does too.
@inline(__always)
func truthy(_ value: Double?) -> Double? {
    guard let value, value != 0, !value.isNaN else { return nil }
    return value
}

/// JavaScript's Math.round: halves go up, toward positive infinity.
@inline(__always)
func jsRound(_ value: Double) -> Double {
    (value + 0.5).rounded(.down)
}

/// A number as JavaScript prints it in a template string, for flag ids.
func jsNumberString(_ value: Double) -> String {
    if value == value.rounded(), abs(value) < 1e15 {
        return String(Int64(value))
    }
    return "\(value)"
}

private func mean(_ values: some Collection<Double>) -> Double {
    var sum = 0.0
    for value in values { sum += value }
    return sum / Double(values.count)
}

private func populationStd(_ values: [Double]) -> Double {
    let m = mean(values)
    var sum = 0.0
    for value in values { sum += (value - m) * (value - m) }
    return (sum / Double(values.count)).squareRoot()
}

private func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    let mid = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
}

// MARK: - Live metrics

/// Metrics as they stand at a playback time, for a readout that follows the
/// video. Rate is the mean of the last few stroke intervals, so it moves with
/// the swimmer's tempo; intervals that span a tracking gap (>= 2x the overall
/// interval) are left out. Once the swim is over the readout settles on the
/// whole-swim figures.
public struct LiveMetrics: Equatable, Sendable {
    public let final: Bool
    public let strokeCount: Int
    public let rateSpm: Double?
    public let strokeIntervalS: Double?
    public let swimTimeS: Double

    public static func at(timeMS: Double, strokes: StrokeSet) -> LiveMetrics {
        let times = strokes.strokeTimesMS
        var count = 0
        while count < times.count, times[count] <= timeMS { count += 1 }

        let final = timeMS >= strokes.activeEndMS
        let swimTimeS = (min(max(timeMS, strokes.activeStartMS), strokes.activeEndMS) - strokes.activeStartMS) / 1000
        if final {
            return LiveMetrics(
                final: true,
                strokeCount: count,
                rateSpm: strokes.rateSpm,
                strokeIntervalS: strokes.strokeIntervalS,
                swimTimeS: swimTimeS
            )
        }

        var recent: [Double] = []
        var i = count - 1
        while i >= 1, recent.count < liveRateIntervals {
            let interval = (times[i] - times[i - 1]) / 1000
            i -= 1
            if let overall = truthy(strokes.strokeIntervalS), interval >= 2 * overall { continue }
            recent.append(interval)
        }
        let interval = recent.isEmpty ? nil : mean(recent)
        return LiveMetrics(
            final: false,
            strokeCount: count,
            rateSpm: truthy(interval).map { 60 / $0 },
            strokeIntervalS: interval,
            swimTimeS: swimTimeS
        )
    }
}

// MARK: - Rate series

/// Stroke rate through the swim, one point per counted event from the second
/// on. Built from the detected events rather than the stroke times: in cycle
/// regime every other stroke time is an estimate, which would fake a perfectly
/// even tempo. Intervals spanning a tracking gap are dropped and the smoothed
/// line restarts after one.
public struct StrokeRateSeries: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public let tMS: Double
        public let intervalS: Double
        public let rateSpm: Double
        public let smoothedRateSpm: Double
        public let afterGap: Bool
    }

    /// Fewest intervals for a first-third against last-third comparison.
    static let fadeMinIntervals = 6

    public let points: [Point]
    /// Spread of the stroke intervals (std / mean), in percent.
    public let variationPct: Double?
    public let minRateSpm: Double?
    public let maxRateSpm: Double?
    public let startRateSpm: Double?
    public let endRateSpm: Double?
    /// Rate in the last third of the intervals against the first third.
    public let fadePct: Double?

    public init(strokes: StrokeSet) {
        let events = strokes.events
        var points: [Point] = []
        var run: [Double] = []
        if events.count >= 2 {
            for i in 1..<events.count {
                let intervalS = (events[i].tMS - events[i - 1].tMS) / 1000 / Double(events[i].contribution)
                if let overall = truthy(strokes.strokeIntervalS), intervalS >= 2 * overall {
                    run = []
                    continue
                }
                let afterGap = run.isEmpty
                run.append(intervalS)
                points.append(Point(
                    tMS: events[i].tMS,
                    intervalS: intervalS,
                    rateSpm: 60 / intervalS,
                    smoothedRateSpm: 60 / mean(run.suffix(liveRateIntervals)),
                    afterGap: afterGap
                ))
            }
        }

        let intervals = points.map(\.intervalS)
        let rates = points.map(\.smoothedRateSpm)
        self.points = points
        variationPct = intervals.count >= 3 ? 100 * populationStd(intervals) / mean(intervals) : nil
        minRateSpm = rates.min()
        maxRateSpm = rates.max()
        if intervals.count >= Self.fadeMinIntervals {
            let third = intervals.count / 3
            let start = 60 / mean(intervals.prefix(third))
            let end = 60 / mean(intervals.suffix(third))
            startRateSpm = start
            endRateSpm = end
            fadePct = 100 * (end / start - 1)
        } else {
            startRateSpm = nil
            endRateSpm = nil
            fadePct = nil
        }
    }
}

// MARK: - Edits

/// The analysis with the swimmer's corrections applied: strokes removed and
/// added by time. Once edited, every stroke stands on its own (no cycle
/// doubling), and rate is re-measured from the corrected stroke times the way
/// the analysis measures it. With no corrections the base comes back as is.
public enum StrokeEdits {
    /// Two strokes this close are the same one. A saved or added stroke can
    /// land on one the counter has: counting both would give an extra stroke
    /// and an enormous (at the same instant, infinite) rate.
    public static let minimumGapMS = 100.0

    public static func hasStroke(near timeMS: Double, in times: [Double]) -> Bool {
        times.contains { abs($0 - timeMS) < minimumGapMS }
    }

    public static func apply(to base: StrokeSet, addedMS: [Double], removedMS: [Double]) -> StrokeSet {
        if addedMS.isEmpty, removedMS.isEmpty { return base }
        let removed = Set(removedMS)
        var times = base.strokeTimesMS.filter { !removed.contains($0) }
        var changed = times.count != base.strokeTimesMS.count
        for time in addedMS where !hasStroke(near: time, in: times) {
            times.append(time)
            changed = true
        }
        if !changed { return base }
        times.sort()
        var strokeIntervalS: Double?
        if times.count >= 3 {
            let intervals = zip(times.dropFirst(), times).map { ($0 - $1) / 1000 }
            let med = median(intervals)
            let accepted = intervals.filter { $0 < 2 * med }
            if !accepted.isEmpty { strokeIntervalS = median(accepted) }
        }
        return StrokeSet(
            edited: true,
            strokeCount: times.count,
            strokeTimesMS: times,
            events: times.map { StrokeEvent(tMS: $0, contribution: 1, peaks: [], strokeTimesMS: [$0]) },
            strokeIntervalS: strokeIntervalS,
            rateSpm: truthy(strokeIntervalS).map { 60 / $0 },
            cycleRegime: base.cycleRegime,
            activeStartMS: min(base.measuredStartMS, times.first ?? .infinity),
            activeEndMS: max(base.activeEndMS, times.last ?? -.infinity),
            measuredStartMS: base.measuredStartMS
        )
    }
}

// MARK: - Flags

/// A spot where the count deserves a second look, for the swimmer to confirm.
public struct StrokeFlag: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        /// Two strokes much further apart than the rest: one or more were
        /// probably missed (tracking dropout, a breath, splash).
        case gap
        /// Two strokes much closer than the rest: probably one counted twice.
        case short
        /// A counted peak that only just cleared the prominence threshold.
        case weak
    }

    public let id: String
    public let kind: Kind
    public let tMS: Double
    /// Gap only: the strokes either side.
    public let startMS: Double?
    public let endMS: Double?
    /// Gap only: how many strokes look missing, and where they would go.
    public let missing: Int
    public let suggestedMS: [Double]
    /// Short and weak: the stroke times a "no" answer removes.
    public let removeMS: [Double]
    /// Weak only: peak prominence over the threshold it had to clear.
    public let strength: Double?
}

public struct FlagConfiguration: Equatable, Sendable {
    public var gapIntervalRatio = 1.6
    public var shortIntervalRatio = 0.6
    public var weakProminenceRatio = 1.25

    public init() {}
    public static let web = FlagConfiguration()
}

public enum StrokeFlags {
    /// `base` is the untouched analysis (for peak strength), `current` the
    /// possibly corrected strokes (for timing).
    public static func find(
        base: StrokeAnalysisResult,
        current: StrokeSet,
        configuration: FlagConfiguration = .web
    ) -> [StrokeFlag] {
        var flags: [StrokeFlag] = []
        let times = current.strokeTimesMS
        var flaggedStrokes = Set<Double>()
        // In cycle regime the second stroke of each cycle is placed by
        // estimate (as are any before the first tracked peak), so its spacing
        // says nothing about a double count.
        var estimated = Set<Double>()
        for event in base.strokes.events {
            for t in event.strokeTimesMS where t != event.tMS { estimated.insert(t) }
        }

        if let intervalS = truthy(current.strokeIntervalS), times.count >= 2 {
            for i in 1..<times.count {
                let a = times[i - 1]
                let b = times[i]
                let ratio = (b - a) / 1000 / intervalS
                if ratio >= configuration.gapIntervalRatio {
                    let missing = max(1, Int(jsRound(ratio)) - 1)
                    let suggested = (0..<missing).map { k in
                        jsRound(a + (Double(k + 1) * (b - a)) / Double(missing + 1))
                    }
                    flags.append(StrokeFlag(
                        id: "gap:\(jsNumberString(a)):\(jsNumberString(b))",
                        kind: .gap,
                        tMS: (a + b) / 2,
                        startMS: a,
                        endMS: b,
                        missing: missing,
                        suggestedMS: suggested,
                        removeMS: [],
                        strength: nil
                    ))
                } else if ratio <= configuration.shortIntervalRatio, !estimated.contains(b) {
                    flags.append(StrokeFlag(
                        id: "short:\(jsNumberString(b))",
                        kind: .short,
                        tMS: b,
                        startMS: nil,
                        endMS: nil,
                        missing: 0,
                        suggestedMS: [],
                        removeMS: [b],
                        strength: nil
                    ))
                    flaggedStrokes.insert(b)
                }
            }
        }

        let currentTimes = Set(times)
        var filled: [WristSide: [Double]] = [:]
        for event in base.strokes.events {
            if !currentTimes.contains(event.tMS) || flaggedStrokes.contains(event.tMS) { continue }
            var strength = 0.0
            for peak in event.peaks {
                let trace = base.trace.wrist(peak.wrist)
                guard let threshold = trace.prominence, threshold > 0 else { continue }
                if filled[peak.wrist] == nil {
                    let fillValue = mean(trace.smoothed.filter(\.isFinite))
                    filled[peak.wrist] = trace.smoothed.map { $0.isFinite ? $0 : fillValue }
                }
                let prominence = PeakDetector.prominence(of: peak.frameIndex, in: filled[peak.wrist]!)
                strength = max(strength, prominence / threshold)
            }
            if strength > 0, strength < configuration.weakProminenceRatio {
                flags.append(StrokeFlag(
                    id: "weak:\(jsNumberString(event.tMS))",
                    kind: .weak,
                    tMS: event.tMS,
                    startMS: nil,
                    endMS: nil,
                    missing: 0,
                    suggestedMS: [],
                    // Lead-in strokes stand on the whole rhythm, not on this peak.
                    removeMS: event.strokeTimesMS.filter { $0 >= event.tMS && currentTimes.contains($0) },
                    strength: strength
                ))
            }
        }
        // Stable by time, as Array.prototype.sort is.
        return flags.enumerated()
            .sorted { $0.element.tMS != $1.element.tMS ? $0.element.tMS < $1.element.tMS : $0.offset < $1.offset }
            .map(\.element)
    }
}
