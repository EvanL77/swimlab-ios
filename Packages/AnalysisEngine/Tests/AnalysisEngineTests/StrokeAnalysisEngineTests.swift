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
            // One-sided clips re-measure the interval from the tracked arm
            // alone; the rate tolerance below covers it.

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
                result.strokes.strokeTimesMS.count,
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

    /// The same made-up clip as swimlab-web's test: the near (left) wrist is
    /// deepest at 1, 3 ... 13 s but untracked before 2 s, the far wrist adds
    /// one stray peak at 8 s, and the clip ends before a stroke at 14 s.
    func testOneSidedStrokesComeFromTheTrackedArm() throws {
        func clip(inViewFromS: Double, still: Bool = false) -> [LandmarkFrame] {
            (0..<340).map { index in
                let t = Double(index) / 25
                func point(_ x: Double, _ y: Double) -> PoseLandmark { PoseLandmark(x: x, y: y, visibility: 0.99) }
                let hidden = PoseLandmark(x: 0.5, y: 0.5, visibility: 0.1)
                // Along the body the arm swings a full torso length each way.
                let near = PoseLandmark(
                    x: 0.4 + 0.2 * sin(.pi * t),
                    y: 0.45 - 0.08 * cos(.pi * t),
                    visibility: t < 2 ? 0.1 : 0.99
                )
                let landmarks: [LandmarkName: PoseLandmark] = [
                    .leftShoulder: point(0.4, 0.4),
                    .rightShoulder: point(0.41, 0.4),
                    .leftHip: point(0.6, 0.42),
                    .rightHip: point(0.61, 0.42),
                    .leftWrist: t < 2 && still ? hidden : near,
                    .rightWrist: t > 7.4 && t < 8.6 ? point(0.3, 0.45 + 0.08 * cos(.pi * (t - 8))) : hidden,
                ]
                return LandmarkFrame(tMS: Int((t * 1000).rounded()), landmarks: t < inViewFromS ? nil : landmarks)
            }
        }

        let result = try StrokeAnalysisEngine().analyze(frames: clip(inViewFromS: 0), fps: 25)
        XCTAssertTrue(result.cycleRegime)
        XCTAssertFalse(result.trace.right.peakIndices.isEmpty, "the stray peak is really there")
        XCTAssertEqual(result.strokes.events.map(\.tMS), [3000, 5000, 7000, 9000, 11000, 13000])
        XCTAssertEqual(result.strokes.strokeTimesMS, (0...13).map { Double($0) * 1000 })
        XCTAssertEqual(result.metrics.strokeCount, 14)
        XCTAssertEqual(try XCTUnwrap(result.strokes.rateSpm), 60, accuracy: 1e-9)
        XCTAssertEqual(result.strokes.activeStartMS, 0)

        // No swimmer in view, no strokes.
        let late = try StrokeAnalysisEngine().analyze(frames: clip(inViewFromS: 1.5), fps: 25)
        XCTAssertEqual(late.strokes.strokeTimesMS.first, 2000)
        // In view but with the arm still until 2 s: nothing before it moves.
        let waiting = try StrokeAnalysisEngine().analyze(frames: clip(inViewFromS: 0, still: true), fps: 25)
        XCTAssertEqual(waiting.strokes.strokeTimesMS.first, 2000)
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

    /// Mirrors the web app's test: one arm, wrist peaks every 1.6 s, the far
    /// wrist seen in the first 40% of the clip only.
    func testOneSidedTrackingDoublesEventsBetween1400And1800MS() throws {
        func point(_ x: Double, _ y: Double) -> PoseLandmark { PoseLandmark(x: x, y: y, visibility: 0.99) }
        func clip(bothArms: Bool) -> [LandmarkFrame] {
            (0..<375).map { index in
                let t = Double(index) / 25.0
                let wrist = point(0.3, 0.45 + 0.08 * sin(2 * .pi * t / 1.6))
                let landmarks: [LandmarkName: PoseLandmark] = [
                    .leftShoulder: point(0.4, 0.4),
                    .rightShoulder: point(0.41, 0.4),
                    .leftHip: point(0.6, 0.42),
                    .rightHip: point(0.61, 0.42),
                    .leftWrist: wrist,
                    .rightWrist: bothArms || index < 150 ? wrist : PoseLandmark(x: 0.5, y: 0.5, visibility: 0.1),
                ]
                return LandmarkFrame(tMS: Int((t * 1000).rounded()), landmarks: landmarks)
            }
        }
        // The near arm takes the other label over its peak at 3.6 s. Coming back
        // at 4 s it leaves a false peak at the edge; at 4.2 s it leaves none.
        let hidden = PoseLandmark(x: 0.5, y: 0.5, visibility: 0.1)
        for toMS in [4000, 4200] {
            let swapped = clip(bothArms: false).prefix(315).map { frame in
                var landmarks = frame.landmarks!
                let near = landmarks[.leftWrist]!
                let swap = frame.tMS >= 3200 && frame.tMS < toMS
                landmarks[.leftWrist] = swap ? hidden : near
                landmarks[.rightWrist] = swap ? near : hidden
                return LandmarkFrame(tMS: frame.tMS, landmarks: landmarks)
            }
            let kept = try StrokeAnalysisEngine().analyze(frames: swapped, fps: 25).strokes
            XCTAssertEqual(kept.strokeCount, 16, "back at \(toMS)")
            XCTAssertEqual(kept.events.map(\.tMS), [400, 2000, 3600, 5200, 6800, 8400, 10000, 11600], "back at \(toMS)")
        }

        // The rate comes from the corrected times: peaks 2 s apart, one of them swapped.
        let body = clip(bothArms: false)[0].landmarks!
        let short = (0..<140).map { index in
            let t = Double(index) / 25.0
            let near = point(0.3, 0.45 + 0.08 * sin(.pi * (t - 0.02)))
            let swap = t >= 4.16 && t < 4.72
            var landmarks = body
            landmarks[.leftWrist] = swap ? hidden : near
            landmarks[.rightWrist] = swap ? near : hidden
            return LandmarkFrame(tMS: Int((t * 1000).rounded()), landmarks: landmarks)
        }
        let corrected = try StrokeAnalysisEngine().analyze(frames: short, fps: 25).strokes
        XCTAssertEqual(corrected.events.map(\.tMS), [520, 2520, 4520])
        XCTAssertEqual(try XCTUnwrap(corrected.rateSpm), 60, accuracy: 1e-9)

        let one = try StrokeAnalysisEngine().analyze(frames: clip(bothArms: false), fps: 25)
        XCTAssertTrue(one.cycleRegime)
        XCTAssertEqual(one.strokes.strokeCount, 18)
        XCTAssertFalse(try StrokeAnalysisEngine().analyze(frames: clip(bothArms: true), fps: 25).cycleRegime)
    }

    func testUnusableLeadInSettingsAreRejected() {
        let frame = LandmarkFrame(tMS: 0, landmarks: nil)
        for configuration in [
            AnalysisConfiguration(leadInMaximumCycles: .max),
            AnalysisConfiguration(leadInMaximumCycles: -1),
            AnalysisConfiguration(leadInMinimumTravel: .nan),
            AnalysisConfiguration(tailToleranceStrokes: .infinity),
        ] {
            XCTAssertThrowsError(try StrokeAnalysisEngine(configuration: configuration).analyze(frames: [frame], fps: 25))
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

    /// Mirrors the web app's test of the same behaviour.
    func testOneSidedClipKeepsToTheTrackedArmsRhythm() throws {
        // Near wrist deepest at 1, 3 ... 13 s. In the dropout clip it vanishes
        // from 5.4 to 6.2 s and comes back mid-descent, so 6.2 s looks like a peak.
        let hidden = PoseLandmark(x: 0.5, y: 0.5, visibility: 0.1)
        func point(_ x: Double, _ y: Double) -> PoseLandmark { PoseLandmark(x: x, y: y, visibility: 0.99) }
        func clip(dropout: Bool, strays: [Double], flat: Bool = false) -> [LandmarkFrame] {
            (0..<350).map { index in
                let t = Double(index) / 25.0
                let bump = dropout && t >= 6.2 && t < 6.6 ? 0.35 * (6.6 - t) : 0
                let stray = strays.first { abs(t - $0) < 0.5 }
                let landmarks: [LandmarkName: PoseLandmark] = [
                    .leftShoulder: point(0.4, 0.4),
                    .rightShoulder: point(0.41, 0.4),
                    .leftHip: point(0.6, 0.42),
                    .rightHip: point(0.61, 0.42),
                    .leftWrist: point(0.4 + 0.2 * sin(.pi * t), flat ? 0.45 : 0.45 - 0.08 * cos(.pi * t) + bump),
                    .rightWrist: stray.map { point(0.3, 0.45 + 0.08 * cos(.pi * (t - $0))) } ?? hidden,
                ]
                return LandmarkFrame(
                    tMS: Int((t * 1000).rounded()),
                    landmarks: dropout && t > 5.4 && t < 6.2 ? nil : landmarks
                )
            }
        }
        let engine = StrokeAnalysisEngine()
        for frames in [clip(dropout: true, strays: [4, 8, 12]), clip(dropout: false, strays: [4, 8, 12])] {
            let strokes = try engine.analyze(frames: frames, fps: 25).strokes
            XCTAssertEqual(strokes.events.map(\.tMS), [1000, 3000, 5000, 7000, 9000, 11000, 13000])
        }
        // Two tracked peaks set the rhythm, wherever the far arm's stray is, if any.
        for strays in [[], [2.0], [4.0]] {
            let short = Array(clip(dropout: false, strays: strays)[5..<120])
            XCTAssertEqual(try engine.analyze(frames: short, fps: 25).strokes.strokeTimesMS, [1000, 2000, 3000, 4000], "strays \(strays)")
        }
        // A dropout peak must not hide the doubling on a short clip either.
        let cropped = Array(clip(dropout: true, strays: [4, 8, 12])[50..<215])
        XCTAssertEqual(try engine.analyze(frames: cropped, fps: 25).strokes.events.map(\.tMS), [3000, 5000, 7000])
        // A tracked arm with no rhythm of its own does not borrow the other's.
        let sparse = clip(dropout: false, strays: [1, 3, 5, 7, 9, 11, 13], flat: true).map { frame in
            let t = Double(frame.tMS) / 1000
            let off = [1.0, 7, 13].map { abs(t - $0) }.min()!
            var landmarks = frame.landmarks!
            landmarks[.leftWrist] = point(landmarks[.leftWrist]!.x, 0.45 + (off < 0.5 ? 0.08 * cos(.pi * off) : 0))
            return LandmarkFrame(tMS: frame.tMS, landmarks: landmarks)
        }
        XCTAssertEqual(try engine.analyze(frames: sparse, fps: 25).strokes.strokeCount, 14)
        // No peak at all from the tracked arm: the other arm's events still count.
        let flat = clip(dropout: false, strays: [1, 3, 5, 7, 9, 11, 13], flat: true)
        XCTAssertEqual(try engine.analyze(frames: flat, fps: 25).strokes.strokeCount, 14)
    }
}
