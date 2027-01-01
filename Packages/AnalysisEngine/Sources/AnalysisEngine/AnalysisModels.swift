import Foundation

public enum WristSide: String, CaseIterable, Codable, Hashable, Sendable {
    case left
    case right
}

/// A signal maximum before cross-wrist deduplication.
public struct ObservedPeak: Equatable, Hashable, Sendable {
    public let wrist: WristSide
    public let frameIndex: Int
    public let tMS: Int

    public init(wrist: WristSide, frameIndex: Int, tMS: Int) {
        precondition(frameIndex >= 0, "A peak must reference a valid frame index.")
        precondition(tMS >= 0, "A peak timestamp cannot be negative.")
        self.wrist = wrist
        self.frameIndex = frameIndex
        self.tMS = tMS
    }
}

/// One physical event after grouping near-coincident left/right peaks.
///
/// Events contribute one stroke normally and two when one-arm tracking has
/// established a trustworthy full-cycle regime. These are the raw groups: with
/// one arm tracked, `StrokeSet` drops events the tracked arm had no part in
/// and places the strokes, so take the count from there.
public struct MergedEvent: Equatable, Sendable {
    public let observedPeaks: [ObservedPeak]
    public let strokeContribution: Int

    /// The event is anchored to its earliest observed peak.
    public var tMS: Int { observedPeaks[0].tMS }

    public init(observedPeaks: [ObservedPeak], strokeContribution: Int) {
        precondition(!observedPeaks.isEmpty, "A merged event needs at least one observed peak.")
        precondition(
            strokeContribution == 1 || strokeContribution == 2,
            "A merged event contributes either one stroke or one full two-stroke cycle."
        )
        self.observedPeaks = observedPeaks.sorted {
            if $0.tMS != $1.tMS { return $0.tMS < $1.tMS }
            if $0.frameIndex != $1.frameIndex { return $0.frameIndex < $1.frameIndex }
            return $0.wrist.rawValue < $1.wrist.rawValue
        }
        self.strokeContribution = strokeContribution
    }
}

/// Count and rate values derived from the same base stroke interval.
public struct AnalysisMetrics: Equatable, Sendable {
    public let strokeCount: Int
    public let strokeIntervalSeconds: Double?

    /// Two alternating hand entries constitute one displayed cycle.
    public var cycleCount: Double { Double(strokeCount) / 2.0 }

    public var strokesPerMinute: Double? {
        strokeIntervalSeconds.map { 60.0 / $0 }
    }

    public var secondsPerStroke: Double? {
        strokeIntervalSeconds
    }

    public var strokesPerSecond: Double? {
        strokeIntervalSeconds.map { 1.0 / $0 }
    }

    public init(strokeCount: Int, strokeIntervalSeconds: Double?) {
        precondition(strokeCount >= 0, "Stroke count cannot be negative.")
        if let strokeIntervalSeconds {
            precondition(
                strokeIntervalSeconds.isFinite && strokeIntervalSeconds > 0,
                "A known stroke interval must be finite and positive."
            )
        }
        self.strokeCount = strokeCount
        self.strokeIntervalSeconds = strokeIntervalSeconds
    }
}

/// The product-facing output of one complete landmark analysis.
public struct StrokeAnalysisResult: Equatable, Sendable {
    public let metrics: AnalysisMetrics
    public let activeFrameRange: Range<Int>
    public let activeWindowStartMS: Int
    public let activeWindowEndMS: Int
    public let poseFramesInActiveWindow: Int
    public let selectedPeriodWrist: WristSide?
    public let periodSeconds: Double?
    public let periodicityStrength: Double
    public let rawPeakCount: Int
    public let mergedEvents: [MergedEvent]
    public let cycleRegime: Bool
    public let observedEventIntervalSeconds: Double?
    /// Counted strokes with their times: what the live readout, the rate
    /// series, the flags and the swimmer's corrections all start from.
    public let strokes: StrokeSet
    /// Tracking coverage over the active window, against the Phase 0 gate.
    public let tracking: TrackingReport
    /// Smoothed wrist signals and peak thresholds, for charts and flags.
    public let trace: AnalysisTrace

    public var eventCount: Int { mergedEvents.count }

    /// A period was found and its autocorrelation clears the threshold.
    public var periodic: Bool {
        periodSeconds != nil && periodicityStrength >= minimumPeriodicityStrength
    }
    let minimumPeriodicityStrength: Double

    /// Whether the count carries a warning, as the web page and
    /// `test/evaluate.mjs` decide it. `strokes` is the current, possibly
    /// corrected, set.
    public func isWarned(for strokes: StrokeSet? = nil) -> Bool {
        !tracking.ok || !periodic || (strokes ?? self.strokes).events.count < 3
    }

    init(
        metrics: AnalysisMetrics,
        activeFrameRange: Range<Int>,
        activeWindowStartMS: Int,
        activeWindowEndMS: Int,
        poseFramesInActiveWindow: Int,
        selectedPeriodWrist: WristSide?,
        periodSeconds: Double?,
        periodicityStrength: Double,
        rawPeakCount: Int,
        mergedEvents: [MergedEvent],
        cycleRegime: Bool,
        observedEventIntervalSeconds: Double?,
        strokes: StrokeSet,
        tracking: TrackingReport,
        trace: AnalysisTrace,
        minimumPeriodicityStrength: Double
    ) {
        self.metrics = metrics
        self.activeFrameRange = activeFrameRange
        self.activeWindowStartMS = activeWindowStartMS
        self.activeWindowEndMS = activeWindowEndMS
        self.poseFramesInActiveWindow = poseFramesInActiveWindow
        self.selectedPeriodWrist = selectedPeriodWrist
        self.periodSeconds = periodSeconds
        self.periodicityStrength = periodicityStrength
        self.rawPeakCount = rawPeakCount
        self.mergedEvents = mergedEvents
        self.cycleRegime = cycleRegime
        self.observedEventIntervalSeconds = observedEventIntervalSeconds
        self.strokes = strokes
        self.tracking = tracking
        self.trace = trace
        self.minimumPeriodicityStrength = minimumPeriodicityStrength
    }
}

/// One counted event with the stroke times it stands for. Times are
/// fractional milliseconds: in cycle regime the second stroke of a cycle sits
/// at the midpoint of two peaks, which can fall on a half millisecond.
public struct StrokeEvent: Equatable, Sendable {
    public let tMS: Double
    public let contribution: Int
    public let peaks: [ObservedPeak]
    public let strokeTimesMS: [Double]

    public init(tMS: Double, contribution: Int, peaks: [ObservedPeak], strokeTimesMS: [Double]) {
        self.tMS = tMS
        self.contribution = contribution
        self.peaks = peaks
        self.strokeTimesMS = strokeTimesMS
    }
}

/// The strokes as they stand: straight from the analysis, or with the
/// swimmer's corrections applied (`edited`).
public struct StrokeSet: Equatable, Sendable {
    public let edited: Bool
    public let strokeCount: Int
    public let strokeTimesMS: [Double]
    public let events: [StrokeEvent]
    public let strokeIntervalS: Double?
    public let rateSpm: Double?
    /// Carried over from the analysis; it only describes the count while
    /// `edited` is false.
    public let cycleRegime: Bool
    public let activeStartMS: Double
    public let activeEndMS: Double
    /// Where tracking starts: `activeStartMS` without lead-in strokes.
    public let measuredStartMS: Double

    public init(
        edited: Bool,
        strokeCount: Int,
        strokeTimesMS: [Double],
        events: [StrokeEvent],
        strokeIntervalS: Double?,
        rateSpm: Double?,
        cycleRegime: Bool,
        activeStartMS: Double,
        activeEndMS: Double,
        measuredStartMS: Double
    ) {
        self.edited = edited
        self.strokeCount = strokeCount
        self.strokeTimesMS = strokeTimesMS
        self.events = events
        self.strokeIntervalS = strokeIntervalS
        self.rateSpm = rateSpm
        self.cycleRegime = cycleRegime
        self.activeStartMS = activeStartMS
        self.activeEndMS = activeEndMS
        self.measuredStartMS = measuredStartMS
    }
}

/// The Phase 0 gate's tracking criteria (signed off 2026-07-07). Footage that
/// misses them loses strokes inside the gaps; it decides trust, never the
/// count itself.
public enum TrackingGate {
    public static let minPosePct = 60.0
    public static let minBestWristPct = 80.0
    public static let maxBestWristGapS = 1.0
}

public struct WristCoverage: Equatable, Sendable {
    /// Share of pose frames in the active window where the wrist signal is valid.
    public let pctOfPose: Double
    public let longestGapS: Double
}

public struct TrackingReport: Equatable, Sendable {
    public let posePct: Double
    public let bestWrist: WristSide
    public let bestWristPct: Double
    public let bestWristGapS: Double
    public let left: WristCoverage
    public let right: WristCoverage
    public let ok: Bool

    public func coverage(_ wrist: WristSide) -> WristCoverage {
        wrist == .left ? left : right
    }
}

public struct WristTrace: Equatable, Sendable {
    /// Interpolated and smoothed signal, one value per frame; NaN where the
    /// wrist was not tracked.
    public let smoothed: [Double]
    public let periodFrames: Double?
    public let periodicityStrength: Double
    public let signalStandardDeviation: Double?
    /// Minimum peak prominence used for this wrist.
    public let prominence: Double?
    public let distanceFrames: Int?
    /// Peaks kept inside the active window, as frame indices.
    public let peakIndices: [Int]

    public static func == (lhs: WristTrace, rhs: WristTrace) -> Bool {
        lhs.smoothed.map(\.bitPattern) == rhs.smoothed.map(\.bitPattern)
            && lhs.periodFrames == rhs.periodFrames
            && lhs.periodicityStrength == rhs.periodicityStrength
            && lhs.signalStandardDeviation == rhs.signalStandardDeviation
            && lhs.prominence == rhs.prominence
            && lhs.distanceFrames == rhs.distanceFrames
            && lhs.peakIndices == rhs.peakIndices
    }
}

public struct AnalysisTrace: Equatable, Sendable {
    public let left: WristTrace
    public let right: WristTrace

    public func wrist(_ side: WristSide) -> WristTrace {
        side == .left ? left : right
    }
}
