import Foundation

/// Frozen Phase 0 constants that define the prototype analysis contract.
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
        activeWindowSeconds: Double = 1.5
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
    }

    public static let phase0 = AnalysisConfiguration()
}
