import Foundation
import XCTest
@testable import AnalysisEngine

final class StrokeAnalysisEngineTests: XCTestCase {
    func testCanonicalFixturesMatchEveryFrozenPipelineStage() throws {
        let expectedContract = try FixtureLoader.decode(
            ExpectedContract.self,
            named: "expected.json"
        )
        let diagnosticContract = try FixtureLoader.decode(
            DiagnosticContract.self,
            named: "intermediates.json"
        )
        let engine = StrokeAnalysisEngine()
        let tolerance = diagnosticContract.numericToleranceAbsolute

        assertConfiguration(
            engine.configuration,
            equals: diagnosticContract.pipelineConstants,
            accuracy: tolerance
        )

        XCTAssertEqual(
            Set(expectedContract.expected.keys),
            Set(diagnosticContract.fixtures.keys)
        )

        for filename in expectedContract.expected.keys.sorted() {
            let fixture = try FixtureLoader.decode(LandmarkFixture.self, named: filename)
            let expected = try XCTUnwrap(expectedContract.expected[filename])
            let diagnostic = try XCTUnwrap(diagnosticContract.fixtures[filename])
            let analysis = try engine.analyzeWithTrace(
                frames: fixture.frames,
                fps: fixture.fps
            )
            let result = analysis.result
            let trace = analysis.trace

            XCTAssertEqual(fixture.frames.count, diagnostic.frameCount, filename)
            XCTAssertEqual(fixture.fps, diagnostic.fps, accuracy: tolerance, filename)
            XCTAssertEqual(
                trace.activeFrameRange,
                diagnostic.activeWindow.start..<diagnostic.activeWindow.endExclusive,
                filename
            )
            XCTAssertEqual(
                trace.poseFramesInActiveWindow,
                diagnostic.activeWindow.poseFrames,
                filename
            )
            XCTAssertEqual(
                result.poseFramesInActiveWindow,
                diagnostic.activeWindow.poseFrames,
                filename
            )
            XCTAssertEqual(
                result.activeWindowStartMS,
                fixture.frames[diagnostic.activeWindow.start].tMS,
                filename
            )
            XCTAssertEqual(
                result.activeWindowEndMS,
                fixture.frames[
                    min(diagnostic.activeWindow.endExclusive, fixture.frames.count - 1)
                ].tMS,
                filename
            )
            assertSignal(
                trace.combinedRawSignal,
                equals: diagnostic.combinedRawSignal,
                accuracy: tolerance,
                context: "\(filename) combined raw signal"
            )

            let configuration = engine.configuration
            XCTAssertEqual(
                Int(
                    (configuration.maxInterpolationGapSeconds * fixture.fps)
                        .rounded(.toNearestOrEven)
                ),
                diagnostic.derivedWindows.interpolationGapThresholdFrames,
                filename
            )
            XCTAssertEqual(
                SignalPipeline.savgolWindowFrames(
                    fps: fixture.fps,
                    configuration: configuration
                ),
                diagnostic.derivedWindows.savgolWindowFrames,
                filename
            )
            XCTAssertEqual(
                max(3, Int(configuration.activeWindowSeconds * fixture.fps)),
                diagnostic.derivedWindows.activeWindowDetectionFrames,
                filename
            )

            for (wrist, key) in [
                (WristSide.left, LandmarkName.leftWrist.rawValue),
                (.right, LandmarkName.rightWrist.rawValue),
            ] {
                let actualWrist = try XCTUnwrap(trace.wrists[wrist], "\(filename) \(key)")
                let expectedWrist = try XCTUnwrap(
                    diagnostic.wrists[key],
                    "\(filename) \(key)"
                )

                assertSignal(
                    actualWrist.rawSignal,
                    equals: expectedWrist.rawSignal,
                    accuracy: tolerance,
                    context: "\(filename) \(key) raw signal"
                )
                XCTAssertEqual(
                    actualWrist.rawSignal.count(where: { !$0.isNaN }),
                    expectedWrist.rawValidFrames,
                    "\(filename) \(key) raw valid frames"
                )
                assertSignal(
                    actualWrist.filledSignal,
                    equals: expectedWrist.filledSignal,
                    accuracy: tolerance,
                    context: "\(filename) \(key) filled signal"
                )
                XCTAssertEqual(
                    actualWrist.filledSignal.count(where: { !$0.isNaN }),
                    expectedWrist.filledValidFrames,
                    "\(filename) \(key) filled valid frames"
                )
                assertSignal(
                    actualWrist.smoothedSignal,
                    equals: expectedWrist.smoothedSignal,
                    accuracy: tolerance,
                    context: "\(filename) \(key) smoothed signal"
                )
                XCTAssertEqual(
                    actualWrist.smoothedSignal.count(where: { !$0.isNaN }),
                    expectedWrist.smoothedValidFrames,
                    "\(filename) \(key) smoothed valid frames"
                )
                XCTAssertEqual(
                    actualWrist.excludedGaps.map { [$0.lowerBound, $0.upperBound] },
                    expectedWrist.excludedGaps,
                    "\(filename) \(key) excluded gaps"
                )
                assertOptionalDouble(
                    actualWrist.periodFrames,
                    equals: expectedWrist.periodFrames,
                    accuracy: tolerance,
                    context: "\(filename) \(key) period frames"
                )
                XCTAssertEqual(
                    actualWrist.periodicityStrength,
                    expectedWrist.acStrength,
                    accuracy: tolerance,
                    "\(filename) \(key) periodicity strength"
                )
                assertOptionalDouble(
                    actualWrist.signalStandardDeviation,
                    equals: expectedWrist.signalStandardDeviation,
                    accuracy: tolerance,
                    context: "\(filename) \(key) standard deviation"
                )
                assertOptionalDouble(
                    actualWrist.prominence,
                    equals: expectedWrist.prominence,
                    accuracy: tolerance,
                    context: "\(filename) \(key) prominence"
                )
                XCTAssertEqual(
                    actualWrist.distanceFrames,
                    expectedWrist.distanceFrames,
                    "\(filename) \(key) peak distance"
                )
                XCTAssertEqual(
                    actualWrist.candidatePeakIndices,
                    expectedWrist.candidatePeakIndices,
                    "\(filename) \(key) candidate peaks"
                )
                XCTAssertEqual(
                    actualWrist.peakIndices,
                    expectedWrist.peakIndices,
                    "\(filename) \(key) final peaks"
                )
            }

            let expectedSelectedWrist = diagnostic.selectedPeriod.wrist.flatMap(wristSide)
            XCTAssertEqual(trace.selectedPeriodWrist, expectedSelectedWrist, filename)
            XCTAssertEqual(result.selectedPeriodWrist, expectedSelectedWrist, filename)
            assertOptionalDouble(
                trace.selectedPeriodFrames,
                equals: diagnostic.selectedPeriod.frames,
                accuracy: tolerance,
                context: "\(filename) selected period frames"
            )
            assertOptionalDouble(
                result.periodSeconds,
                equals: diagnostic.selectedPeriod.seconds,
                accuracy: tolerance,
                context: "\(filename) selected period seconds"
            )
            XCTAssertEqual(
                trace.selectedPeriodicityStrength,
                diagnostic.selectedPeriod.acStrength,
                accuracy: tolerance,
                "\(filename) selected periodicity strength"
            )
            XCTAssertEqual(
                result.periodicityStrength,
                diagnostic.selectedPeriod.acStrength,
                accuracy: tolerance,
                "\(filename) result periodicity strength"
            )
            XCTAssertEqual(
                trace.deduplicationToleranceSeconds,
                diagnostic.deduplicationToleranceSeconds,
                accuracy: tolerance,
                "\(filename) deduplication tolerance"
            )
            XCTAssertEqual(
                trace.allPeaks.map(\.tMS),
                diagnostic.allPeakTMS,
                "\(filename) all peak timestamps"
            )
            XCTAssertEqual(
                result.rawPeakCount,
                diagnostic.allPeakTMS.count,
                "\(filename) raw peak count"
            )
            XCTAssertEqual(
                result.mergedEvents.map(\.tMS),
                diagnostic.strokeTMS,
                "\(filename) event timestamps"
            )
            XCTAssertEqual(result.eventCount, diagnostic.strokeTMS.count, filename)
            assertDoubleArray(
                trace.eventIntervalsSeconds,
                equals: diagnostic.eventIntervalsSeconds,
                accuracy: tolerance,
                context: "\(filename) event intervals"
            )
            assertDoubleArray(
                trace.acceptedIntervalsSeconds,
                equals: diagnostic.acceptedIntervalsSeconds,
                accuracy: tolerance,
                context: "\(filename) accepted intervals"
            )
            assertOptionalDouble(
                trace.observedIntervalSeconds,
                equals: diagnostic.observedIntervalSeconds,
                accuracy: tolerance,
                context: "\(filename) observed interval"
            )
            assertOptionalDouble(
                result.observedEventIntervalSeconds,
                equals: diagnostic.observedIntervalSeconds,
                accuracy: tolerance,
                context: "\(filename) result observed interval"
            )
            assertOptionalDouble(
                trace.strokeIntervalSeconds,
                equals: diagnostic.strokeIntervalSeconds,
                accuracy: tolerance,
                context: "\(filename) stroke interval"
            )
            assertOptionalDouble(
                result.metrics.strokeIntervalSeconds,
                equals: diagnostic.strokeIntervalSeconds,
                accuracy: tolerance,
                context: "\(filename) result stroke interval"
            )

            XCTAssertLessThanOrEqual(
                abs(result.metrics.strokeCount - expected.strokeCount),
                expected.tolerances.strokeCount,
                "\(filename) stroke count"
            )
            XCTAssertEqual(result.cycleRegime, expected.cycleRegime, filename)
            XCTAssertTrue(
                result.mergedEvents.allSatisfy {
                    $0.strokeContribution == (expected.cycleRegime ? 2 : 1)
                },
                "\(filename) event contribution"
            )
            XCTAssertEqual(
                result.metrics.strokeCount,
                result.mergedEvents.reduce(0) { $0 + $1.strokeContribution },
                filename
            )
            assertPercentDifference(
                try XCTUnwrap(result.metrics.strokesPerMinute),
                expected.rateSPM,
                maximumPercent: expected.tolerances.ratePercent,
                context: "\(filename) stroke rate"
            )
            assertPercentDifference(
                try XCTUnwrap(result.periodSeconds),
                expected.periodSeconds,
                maximumPercent: expected.tolerances.periodPercent,
                context: "\(filename) period"
            )
        }
    }

    func testEmptyInputIsRejected() {
        XCTAssertThrowsError(
            try StrokeAnalysisEngine().analyze(frames: [], fps: 30)
        ) { error in
            XCTAssertEqual(error as? AnalysisError, .noFrames)
        }
    }

    func testInvalidFrameRatesAreRejected() {
        let frame = LandmarkFrame(tMS: 0, landmarks: nil)

        for fps in [0.0, -30.0, .nan, .infinity] {
            XCTAssertThrowsError(
                try StrokeAnalysisEngine().analyze(frames: [frame], fps: fps),
                "Expected fps \(fps) to be rejected"
            ) { error in
                XCTAssertEqual(error as? AnalysisError, .invalidFrameRate)
            }
        }
    }

    func testDuplicateTimestampsAreRejected() {
        let frames = [
            LandmarkFrame(tMS: 100, landmarks: nil),
            LandmarkFrame(tMS: 100, landmarks: nil),
        ]

        XCTAssertThrowsError(
            try StrokeAnalysisEngine().analyze(frames: frames, fps: 30)
        ) { error in
            XCTAssertEqual(
                error as? AnalysisError,
                .nonIncreasingTimestamp(index: 1)
            )
        }
    }

    func testCancelledAnalysisStopsBeforeSignalProcessing() async {
        let task = Task.detached { () throws -> StrokeAnalysisResult in
            withUnsafeCurrentTask { $0?.cancel() }
            return try StrokeAnalysisEngine().analyze(
                frames: [LandmarkFrame(tMS: 0, landmarks: nil)],
                fps: 30
            )
        }

        do {
            _ = try await task.value
            XCTFail("Expected cancellation to propagate from the engine")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    private func wristSide(for landmarkName: String) -> WristSide? {
        switch landmarkName {
        case LandmarkName.leftWrist.rawValue:
            return .left
        case LandmarkName.rightWrist.rawValue:
            return .right
        default:
            return nil
        }
    }

    private func assertConfiguration(
        _ actual: AnalysisConfiguration,
        equals expected: DiagnosticContract.PipelineConstants,
        accuracy: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.visibilityThreshold, expected.visibilityThreshold, file: file, line: line)
        XCTAssertEqual(actual.maxInterpolationGapSeconds, expected.maxInterpolationGapSeconds, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.smoothingWindowSeconds, expected.smoothingWindowSeconds, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.savgolPolynomialOrder, expected.savgolPolynomialOrder, file: file, line: line)
        XCTAssertEqual(actual.prominenceStandardDeviationFraction, expected.prominenceStandardDeviationFraction, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.minimumPeriodSeconds, expected.minimumPeriodSeconds, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.maximumPeriodSeconds, expected.maximumPeriodSeconds, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.minimumPeriodicityStrength, expected.minimumPeriodicityStrength, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.cycleMaximumStrokeSeconds, expected.cycleMaximumStrokeSeconds, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.activeWindowSeconds, expected.activeWindowSeconds, accuracy: accuracy, file: file, line: line)
    }

    private func assertSignal(
        _ actual: [Double],
        equals expected: [Double?],
        accuracy: Double,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard actual.count == expected.count else {
            XCTFail(
                "\(context): count \(actual.count), expected \(expected.count)",
                file: file,
                line: line
            )
            return
        }

        var mismatchCount = 0
        var firstMismatches: [String] = []
        for index in actual.indices {
            let matches: Bool
            if let expectedValue = expected[index] {
                matches = actual[index].isFinite
                    && abs(actual[index] - expectedValue) <= accuracy
            } else {
                matches = actual[index].isNaN
            }

            if !matches {
                mismatchCount += 1
                if firstMismatches.count < 5 {
                    firstMismatches.append(
                        "[\(index)] actual=\(actual[index]), expected=\(String(describing: expected[index]))"
                    )
                }
            }
        }

        if mismatchCount > 0 {
            XCTFail(
                "\(context): \(mismatchCount) mismatches; \(firstMismatches.joined(separator: "; "))",
                file: file,
                line: line
            )
        }
    }

    private func assertDoubleArray(
        _ actual: [Double],
        equals expected: [Double],
        accuracy: Double,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard actual.count == expected.count else {
            XCTFail(
                "\(context): count \(actual.count), expected \(expected.count)",
                file: file,
                line: line
            )
            return
        }

        for index in actual.indices {
            XCTAssertEqual(
                actual[index],
                expected[index],
                accuracy: accuracy,
                "\(context) at index \(index)",
                file: file,
                line: line
            )
        }
    }

    private func assertOptionalDouble(
        _ actual: Double?,
        equals expected: Double?,
        accuracy: Double,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        switch (actual, expected) {
        case let (actual?, expected?):
            XCTAssertEqual(
                actual,
                expected,
                accuracy: accuracy,
                context,
                file: file,
                line: line
            )
        case (nil, nil):
            break
        default:
            XCTFail(
                "\(context): actual \(String(describing: actual)), expected \(String(describing: expected))",
                file: file,
                line: line
            )
        }
    }

    private func assertPercentDifference(
        _ actual: Double,
        _ expected: Double,
        maximumPercent: Double,
        context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let difference = abs(actual - expected) / abs(expected) * 100.0
        XCTAssertLessThanOrEqual(
            difference,
            maximumPercent,
            "\(context): \(actual), expected \(expected) (\(difference)% difference)",
            file: file,
            line: line
        )
    }
}
