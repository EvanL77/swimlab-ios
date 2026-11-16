import XCTest
@testable import AnalysisEngine

final class SignalPipelineTests: XCTestCase {
    func testBuildSignalUsesTorsoNormalizationAndStrictVisibility() {
        let visible = makeLandmarks(leftWristVisibility: 0.9)
        let thresholdOnly = makeLandmarks(leftWristVisibility: 0.5)
        let frames = [
            LandmarkFrame(tMS: 0, landmarks: visible),
            LandmarkFrame(tMS: 1, landmarks: nil),
            LandmarkFrame(tMS: 2, landmarks: thresholdOnly),
        ]

        let signal = SignalPipeline.buildSignal(frames: frames, wrist: .left)

        XCTAssertEqual(signal[0], 0.5, accuracy: 1e-12)
        XCTAssertTrue(signal[1].isNaN)
        XCTAssertTrue(signal[2].isNaN)
    }

    func testBuildSignalTreatsNonFiniteLandmarksAsGaps() {
        var landmarks = makeLandmarks(leftWristVisibility: 0.9)
        landmarks[.leftWrist] = PoseLandmark(
            x: 0.1,
            y: .infinity,
            visibility: 0.9
        )
        let wristInvalid = SignalPipeline.buildSignal(
            frames: [LandmarkFrame(tMS: 0, landmarks: landmarks)],
            wrist: .left
        )
        XCTAssertTrue(wristInvalid[0].isNaN)

        landmarks = makeLandmarks(leftWristVisibility: 0.9)
        landmarks[.leftShoulder] = PoseLandmark(
            x: .nan,
            y: 0.2,
            visibility: 0.9
        )
        let torsoInvalid = SignalPipeline.buildSignal(
            frames: [LandmarkFrame(tMS: 0, landmarks: landmarks)],
            wrist: .left
        )
        XCTAssertTrue(torsoInvalid[0].isNaN)
    }

    func testCombineRawMatchesNanMeanPerFrame() {
        let combined = SignalPipeline.combineRaw(
            left: [.nan, 2.0, 4.0, .nan],
            right: [.nan, .nan, 8.0, 10.0]
        )

        XCTAssertTrue(combined[0].isNaN)
        XCTAssertEqual(combined[1], 2.0)
        XCTAssertEqual(combined[2], 6.0)
        XCTAssertEqual(combined[3], 10.0)
    }

    func testInterpolationUsesStrictGapThresholdAndRequiresBounds() {
        let signal: [Double] = [
            .nan,
            0.0,
            .nan, .nan, .nan, .nan,
            5.0,
            .nan, .nan, .nan, .nan, .nan,
            11.0,
            .nan,
        ]

        let result = SignalPipeline.interpolateShortGaps(signal: signal, fps: 10.0)

        XCTAssertEqual(result.excluded, [0..<1, 7..<12, 13..<14])
        XCTAssertTrue(result.signal[0].isNaN)
        XCTAssertEqual(Array(result.signal[1...6]), [0, 1, 2, 3, 4, 5])
        XCTAssertTrue(result.signal[7...11].allSatisfy(\.isNaN))
        XCTAssertEqual(result.signal[12], 11.0)
        XCTAssertTrue(result.signal[13].isNaN)

        // 0.5 * 5 fps is 2.5. Python rounds that tie to the even integer 2,
        // and a two-frame gap is excluded because the comparison is strict.
        let tieResult = SignalPipeline.interpolateShortGaps(
            signal: [0.0, .nan, .nan, 3.0],
            fps: 5.0
        )
        XCTAssertEqual(tieResult.excluded, [1..<3])
    }

    func testDetectActiveWindowReturnsLongestRollingDeviationRun() {
        let signal: [Double] = [
            0, 0, 0, 0,
            -1, 1, -1, 1, -1, 1,
            0, 0, 0, 0,
        ]

        XCTAssertEqual(
            SignalPipeline.detectActiveWindow(signal: signal, fps: 2.0),
            4..<11
        )
        XCTAssertEqual(
            SignalPipeline.detectActiveWindow(signal: [.nan, .nan, .nan], fps: 2.0),
            0..<3
        )
    }

    func testDetectActiveWindowBridgesOnlyShortBoundedLulls() {
        // The rolling-deviation mask for this signal at 10 fps is:
        // false x2, true x14, false x1, true x14, false x1.
        // The one-frame bounded lull is part of the same swim bout.
        var signal = Array(repeating: 0.0, count: 32)
        signal[8] = 1.0
        signal[23] = 1.0
        var configuration = AnalysisConfiguration.phase0

        XCTAssertEqual(
            SignalPipeline.detectActiveWindow(
                signal: signal,
                fps: 10.0,
                configuration: configuration
            ),
            2..<31
        )

        // The threshold is strict, matching interpolation: a one-frame lull
        // is not bridged when the rounded limit is exactly one frame.
        configuration.maxInterpolationGapSeconds = 0.1
        XCTAssertEqual(
            SignalPipeline.detectActiveWindow(
                signal: signal,
                fps: 10.0,
                configuration: configuration
            ),
            2..<16
        )
    }

    func testSavitzkyGolayMatchesScipyInterpEdgesAndPreservesShortSegments() {
        // scipy.signal.savgol_filter([3,-1,4,1,5,9,2,6,5], 5, 2,
        //                            mode="interp")
        let expected = [
            2.3428571428571425,
            1.228571428571428,
            1.2571428571428562,
            2.885714285714285,
            5.342857142857141,
            6.171428571428568,
            5.257142857142855,
            5.028571428571428,
            4.94285714285714,
        ]
        let signal: [Double] = [3, -1, 4, 1, 5, 9, 2, 6, 5, .nan, 10, 20, 30]

        // 0.3 * 15 fps is 4.5; ties-to-even gives 4, then the required odd
        // Savitzky-Golay window is 5.
        XCTAssertEqual(SignalPipeline.savgolWindowFrames(fps: 15.0), 5)

        let smoothed = SignalPipeline.smooth(signal: signal, fps: 15.0)
        for index in expected.indices {
            XCTAssertEqual(smoothed[index], expected[index], accuracy: 1e-12)
        }
        XCTAssertTrue(smoothed[9].isNaN)
        XCTAssertEqual(Array(smoothed[10...12]), [10, 20, 30])
    }

    private func makeLandmarks(leftWristVisibility: Float) -> [LandmarkName: PoseLandmark] {
        [
            .leftShoulder: PoseLandmark(x: 0.2, y: 0.2, visibility: 0.9),
            .rightShoulder: PoseLandmark(x: 0.8, y: 0.2, visibility: 0.9),
            .leftHip: PoseLandmark(x: 0.2, y: 0.8, visibility: 0.9),
            .rightHip: PoseLandmark(x: 0.8, y: 0.8, visibility: 0.9),
            .leftWrist: PoseLandmark(
                x: 0.1,
                y: 0.5,
                visibility: leftWristVisibility
            ),
            .rightWrist: PoseLandmark(x: 0.9, y: 0.5, visibility: 0.9),
        ]
    }
}
