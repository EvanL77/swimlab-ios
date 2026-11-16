import Foundation
import XCTest
@testable import AnalysisEngine

struct LandmarkFixture: Decodable {
    let video: String
    let fps: Double
    let width: Int
    let height: Int
    let model: String
    let frames: [LandmarkFrame]
}

struct ExpectedContract: Decodable {
    struct FixtureExpectation: Decodable {
        struct Tolerances: Decodable {
            let strokeCount: Int
            let ratePercent: Double
            let periodPercent: Double

            enum CodingKeys: String, CodingKey {
                case strokeCount = "stroke_count"
                case ratePercent = "rate_pct"
                case periodPercent = "period_pct"
            }
        }

        let manualCount: Int
        let strokeCount: Int
        let cycleRegime: Bool
        let rateSPM: Double
        let periodSeconds: Double
        let tolerances: Tolerances

        enum CodingKeys: String, CodingKey {
            case manualCount = "manual_count"
            case strokeCount = "stroke_count"
            case cycleRegime = "cycle_regime"
            case rateSPM = "rate_spm"
            case periodSeconds = "period_s"
            case tolerances
        }
    }

    let expected: [String: FixtureExpectation]
}

struct DiagnosticContract: Decodable {
    struct PipelineConstants: Decodable {
        let visibilityThreshold: Float
        let maxInterpolationGapSeconds: Double
        let smoothingWindowSeconds: Double
        let savgolPolynomialOrder: Int
        let prominenceStandardDeviationFraction: Double
        let minimumPeriodSeconds: Double
        let maximumPeriodSeconds: Double
        let minimumPeriodicityStrength: Double
        let cycleMaximumStrokeSeconds: Double
        let activeWindowSeconds: Double

        enum CodingKeys: String, CodingKey {
            case visibilityThreshold = "visibility_threshold"
            case maxInterpolationGapSeconds = "max_interpolation_gap_s"
            case smoothingWindowSeconds = "smooth_window_s"
            case savgolPolynomialOrder = "savgol_polyorder"
            case prominenceStandardDeviationFraction = "prominence_std_fraction"
            case minimumPeriodSeconds = "min_period_s"
            case maximumPeriodSeconds = "max_period_s"
            case minimumPeriodicityStrength = "periodicity_min_ac"
            case cycleMaximumStrokeSeconds = "cycle_max_stroke_s"
            case activeWindowSeconds = "active_window_s"
        }
    }

    struct FixtureDiagnostic: Decodable {
        struct ActiveWindow: Decodable {
            let start: Int
            let endExclusive: Int
            let poseFrames: Int

            enum CodingKeys: String, CodingKey {
                case start
                case endExclusive = "end_exclusive"
                case poseFrames = "pose_frames"
            }
        }

        struct DerivedWindows: Decodable {
            let interpolationGapThresholdFrames: Int
            let savgolWindowFrames: Int
            let activeWindowDetectionFrames: Int

            enum CodingKeys: String, CodingKey {
                case interpolationGapThresholdFrames = "interpolation_gap_threshold_frames"
                case savgolWindowFrames = "savgol_window_frames"
                case activeWindowDetectionFrames = "active_window_detection_frames"
            }
        }

        struct WristDiagnostic: Decodable {
            let rawSignal: [Double?]
            let rawValidFrames: Int
            let filledSignal: [Double?]
            let filledValidFrames: Int
            let smoothedSignal: [Double?]
            let smoothedValidFrames: Int
            let excludedGaps: [[Int]]
            let periodFrames: Double?
            let acStrength: Double
            let signalStandardDeviation: Double?
            let prominence: Double?
            let distanceFrames: Int?
            let candidatePeakIndices: [Int]
            let peakIndices: [Int]

            enum CodingKeys: String, CodingKey {
                case rawSignal = "raw_signal"
                case rawValidFrames = "raw_valid_frames"
                case filledSignal = "filled_signal"
                case filledValidFrames = "filled_valid_frames"
                case smoothedSignal = "smoothed_signal"
                case smoothedValidFrames = "smoothed_valid_frames"
                case excludedGaps = "excluded_gaps"
                case periodFrames = "period_frames"
                case acStrength = "ac_strength"
                case signalStandardDeviation = "signal_std"
                case prominence
                case distanceFrames = "distance_frames"
                case candidatePeakIndices = "candidate_peak_indices"
                case peakIndices = "peak_indices"
            }
        }

        struct SelectedPeriod: Decodable {
            let wrist: String?
            let frames: Double?
            let seconds: Double?
            let acStrength: Double

            enum CodingKeys: String, CodingKey {
                case wrist
                case frames
                case seconds
                case acStrength = "ac_strength"
            }
        }

        let frameCount: Int
        let fps: Double
        let activeWindow: ActiveWindow
        let derivedWindows: DerivedWindows
        let combinedRawSignal: [Double?]
        let wrists: [String: WristDiagnostic]
        let selectedPeriod: SelectedPeriod
        let deduplicationToleranceSeconds: Double
        let allPeakTMS: [Int]
        let strokeTMS: [Int]
        let eventIntervalsSeconds: [Double]
        let acceptedIntervalsSeconds: [Double]
        let observedIntervalSeconds: Double?
        let strokeIntervalSeconds: Double?

        enum CodingKeys: String, CodingKey {
            case frameCount = "frame_count"
            case fps
            case activeWindow = "active_window_frames"
            case derivedWindows = "derived_windows"
            case combinedRawSignal = "combined_raw_signal"
            case wrists
            case selectedPeriod = "selected_period"
            case deduplicationToleranceSeconds = "dedup_tolerance_s"
            case allPeakTMS = "all_peak_t_ms"
            case strokeTMS = "stroke_t_ms"
            case eventIntervalsSeconds = "event_intervals_s"
            case acceptedIntervalsSeconds = "accepted_intervals_s"
            case observedIntervalSeconds = "observed_interval_s"
            case strokeIntervalSeconds = "stroke_interval_s"
        }
    }

    let schemaVersion: Int
    let numericToleranceAbsolute: Double
    let pipelineConstants: PipelineConstants
    let fixtures: [String: FixtureDiagnostic]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case numericToleranceAbsolute = "numeric_tolerance_abs"
        case pipelineConstants = "pipeline_constants"
        case fixtures
    }
}

enum FixtureLoader {
    static func data(named filename: String) throws -> Data {
        let parts = filename.split(separator: ".", maxSplits: 1).map(String.init)
        let name = parts[0]
        let fileExtension = parts.count == 2 ? parts[1] : nil
        let url = try XCTUnwrap(
            Bundle.module.url(
                forResource: name,
                withExtension: fileExtension,
                subdirectory: "Fixtures"
            ),
            "Missing fixture resource: \(filename)"
        )
        return try Data(contentsOf: url)
    }

    static func decode<T: Decodable>(_ type: T.Type, named filename: String) throws -> T {
        try JSONDecoder().decode(type, from: data(named: filename))
    }
}
