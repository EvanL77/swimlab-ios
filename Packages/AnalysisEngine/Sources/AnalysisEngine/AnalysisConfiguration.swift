import Foundation

/// The analysis constants, matching `ANALYSIS_CONFIG` in swimlab-web. The
/// first ten are the frozen Phase 0 contract.
public struct AnalysisConfiguration: Equatable, Sendable {
    public var visibilityThreshold: Float
    public var maxInterpolationGapSeconds: Double
    public var smoothingWindowSeconds: Double
    public var savgolPolynomialOrder: Int
    public var prominenceStandardDeviationFraction: Double
    public var minimumPeriodSeconds: Double
    public var maximumPeriodSeconds: Double
    public var minimumPeriodicityStrength: Double
    public var cycleMaximumStrokeSeconds: Double
    public var activeWindowSeconds: Double
    /// One-sided tracking: the near arm tracked in at least this share of
    /// pose frames and the far arm in no more than the next one. Events from
    /// such a clip are whole arm cycles when at least
    /// `oneSidedMinimumCycleSeconds` apart, even under
    /// `cycleMaximumStrokeSeconds`.
    public var oneSidedMinimumBestWristPercent: Double
    public var oneSidedMaximumOtherWristPercent: Double
    public var oneSidedMinimumCycleSeconds: Double
    /// Most arm cycles placed by rhythm before a one-sided clip's first peak.
    public var leadInMaximumCycles: Int
    /// ... and only while the wrist travels at least this many torso lengths
    /// along the body per stroke: someone standing or gliding is not stroking.
    public var leadInMinimumTravel: Double
    /// The last estimated stroke still counts if it lands at most this fraction
    /// of a stroke after the swim ends: the rhythm is not exact to the frame.
    public var tailToleranceStrokes: Double

    public init(
        visibilityThreshold: Float = 0.5,
        maxInterpolationGapSeconds: Double = 0.5,
        smoothingWindowSeconds: Double = 0.3,
        savgolPolynomialOrder: Int = 2,
        prominenceStandardDeviationFraction: Double = 0.5,
        minimumPeriodSeconds: Double = 0.4,
        maximumPeriodSeconds: Double = 5.0,
        minimumPeriodicityStrength: Double = 0.25,
        cycleMaximumStrokeSeconds: Double = 1.8,
        activeWindowSeconds: Double = 1.5,
        oneSidedMinimumBestWristPercent: Double = 90,
        oneSidedMaximumOtherWristPercent: Double = 50,
        oneSidedMinimumCycleSeconds: Double = 1.4,
        leadInMaximumCycles: Int = 2,
        leadInMinimumTravel: Double = 0.5,
        tailToleranceStrokes: Double = 0.25
    ) {
        self.visibilityThreshold = visibilityThreshold
        self.maxInterpolationGapSeconds = maxInterpolationGapSeconds
        self.smoothingWindowSeconds = smoothingWindowSeconds
        self.savgolPolynomialOrder = savgolPolynomialOrder
        self.prominenceStandardDeviationFraction = prominenceStandardDeviationFraction
        self.minimumPeriodSeconds = minimumPeriodSeconds
        self.maximumPeriodSeconds = maximumPeriodSeconds
        self.minimumPeriodicityStrength = minimumPeriodicityStrength
        self.cycleMaximumStrokeSeconds = cycleMaximumStrokeSeconds
        self.activeWindowSeconds = activeWindowSeconds
        self.oneSidedMinimumBestWristPercent = oneSidedMinimumBestWristPercent
        self.oneSidedMaximumOtherWristPercent = oneSidedMaximumOtherWristPercent
        self.oneSidedMinimumCycleSeconds = oneSidedMinimumCycleSeconds
        self.leadInMaximumCycles = leadInMaximumCycles
        self.leadInMinimumTravel = leadInMinimumTravel
        self.tailToleranceStrokes = tailToleranceStrokes
    }

    public static let phase0 = AnalysisConfiguration()
}
