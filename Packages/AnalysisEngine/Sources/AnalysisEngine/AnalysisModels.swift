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
/// established a trustworthy full-cycle regime. Count is therefore the sum of
/// `strokeContribution`, never merely the number of merged events.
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

    public var eventCount: Int { mergedEvents.count }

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
        observedEventIntervalSeconds: Double?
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
    }
}
