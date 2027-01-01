import Foundation
import XCTest
@testable import AnalysisEngine

/// Replays the web app's golden files (swimlab-web `test/export-goldens.mjs`)
/// through the Swift engine. The JavaScript in swimlab-web index.html is the
/// oracle for the review layer: counts, regime, stroke times' order, flags,
/// ids and the tracking verdict must match exactly, and every number within
/// 1e-6. A failure here after the web analysis changes means the Swift port
/// has fallen behind; port the change, never retune here.
final class WebGoldenTests: XCTestCase {
    static let tolerance = 1e-6

    /// The three Phase 0 fixtures, the ten hand-labelled web clips, and two
    /// clips as the iOS app extracted them.
    static let cases: [(golden: String, landmarks: String)] = [
        ("ben_landmarks", "ben_landmarks.json"),
        ("jcc_v2_landmarks", "jcc_v2_landmarks.json"),
        ("yt_short_closeup_landmarks", "yt_short_closeup_landmarks.json"),
        ("ben.MOV", "web/clips/ben.MOV.json"),
        ("jcc_v2.mov", "web/clips/jcc_v2.mov.json"),
        ("ben2.MOV", "web/clips/ben2.MOV.json"),
        ("evan2.MOV", "web/clips/evan2.MOV.json"),
        ("yt_short.mp4", "web/clips/yt_short.mp4.json"),
        ("wiffen.mov", "web/clips/wiffen.mov.json"),
        ("ncaa.MOV", "web/clips/ncaa.MOV.json"),
        ("1500.mov", "web/clips/1500.mov.json"),
        ("100.mov", "web/clips/100.mov.json"),
        ("50.mov", "web/clips/50.mov.json"),
        // Landmarks the iOS app extracted, where the two apps' tracking differs.
        ("extra_ios_ben.MOV", "web/ios/ios_ben.MOV.json"),
        ("extra_ios_jcc_v2.mov", "web/ios/ios_jcc_v2.mov.json"),
    ]

    func testEveryGoldenFileIsCovered() throws {
        let directory = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/web", withExtension: nil))
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".golden.json") }
            .map { String($0.dropLast(".golden.json".count)) }
        XCTAssertEqual(Set(onDisk), Set(Self.cases.map(\.golden)))
        XCTAssertEqual(onDisk.count, 15)
    }

    func testConstantsMatchTheWebApp() throws {
        let golden = try Golden(named: "ben.MOV")
        let constants = golden.root["constants"] as! [String: Any]
        let gate = constants["trackingGate"] as! [String: Any]
        XCTAssertEqual(gate["minPosePct"] as? Double, TrackingGate.minPosePct)
        XCTAssertEqual(gate["minBestWristPct"] as? Double, TrackingGate.minBestWristPct)
        XCTAssertEqual(gate["maxBestWristGapS"] as? Double, TrackingGate.maxBestWristGapS)
        let flags = constants["flags"] as! [String: Any]
        XCTAssertEqual(flags["gapIntervalRatio"] as? Double, FlagConfiguration.web.gapIntervalRatio)
        XCTAssertEqual(flags["shortIntervalRatio"] as? Double, FlagConfiguration.web.shortIntervalRatio)
        XCTAssertEqual(flags["weakProminenceRatio"] as? Double, FlagConfiguration.web.weakProminenceRatio)
        let analysis = constants["analysis"] as! [String: Any]
        let config = AnalysisConfiguration.phase0
        XCTAssertEqual(analysis["visibilityThreshold"] as? Double, Double(config.visibilityThreshold))
        XCTAssertEqual(analysis["maxInterpolationGapS"] as? Double, config.maxInterpolationGapSeconds)
        XCTAssertEqual(analysis["smoothWindowS"] as? Double, config.smoothingWindowSeconds)
        XCTAssertEqual(analysis["savgolPolyorder"] as? Int, config.savgolPolynomialOrder)
        XCTAssertEqual(analysis["prominenceStdFraction"] as? Double, config.prominenceStandardDeviationFraction)
        XCTAssertEqual(analysis["minPeriodS"] as? Double, config.minimumPeriodSeconds)
        XCTAssertEqual(analysis["maxPeriodS"] as? Double, config.maximumPeriodSeconds)
        XCTAssertEqual(analysis["periodicityMinAc"] as? Double, config.minimumPeriodicityStrength)
        XCTAssertEqual(analysis["cycleMaxStrokeS"] as? Double, config.cycleMaximumStrokeSeconds)
        XCTAssertEqual(analysis["activeWindowS"] as? Double, config.activeWindowSeconds)
        XCTAssertEqual(analysis["oneSidedMinBestPct"] as? Double, config.oneSidedMinimumBestWristPercent)
        XCTAssertEqual(analysis["oneSidedMaxOtherPct"] as? Double, config.oneSidedMaximumOtherWristPercent)
        XCTAssertEqual(analysis["oneSidedMinCycleS"] as? Double, config.oneSidedMinimumCycleSeconds)
        XCTAssertEqual(analysis["leadInMaxCycles"] as? Int, config.leadInMaximumCycles)
        XCTAssertEqual(analysis["leadInMinTravel"] as? Double, config.leadInMinimumTravel)
        XCTAssertEqual(analysis["tailToleranceStrokes"] as? Double, config.tailToleranceStrokes)
    }

    func testAnalysisMatchesTheWebApp() throws {
        for testCase in Self.cases {
            let golden = try Golden(named: testCase.golden)
            let (fixture, base) = try golden.analyze(landmarks: testCase.landmarks)
            let name = testCase.golden
            let analysis = golden.root["analysis"] as! [String: Any]

            XCTAssertEqual(fixture.frames.count, golden.root["frameCount"] as? Int, name)
            close(base.periodSeconds, analysis["periodS"], "\(name) periodS")
            close(base.periodicityStrength, analysis["periodicityStrength"], "\(name) periodicityStrength")
            XCTAssertEqual(base.periodic, analysis["periodic"] as? Bool, "\(name) periodic")
            XCTAssertEqual(base.isWarned(), analysis["warned"] as? Bool, "\(name) warned")
            XCTAssertEqual(base.rawPeakCount, analysis["rawPeakCount"] as? Int, "\(name) rawPeakCount")
            XCTAssertEqual(base.poseFramesInActiveWindow, analysis["poseFramesInActiveWindow"] as? Int, name)

            let window = analysis["activeWindow"] as! [String: Any]
            XCTAssertEqual(base.activeFrameRange.lowerBound, window["start"] as? Int, name)
            XCTAssertEqual(base.activeFrameRange.upperBound, window["endExclusive"] as? Int, name)
            close(base.strokes.activeStartMS, window["startMS"], "\(name) startMS")
            XCTAssertEqual(base.activeWindowStartMS, window["measuredStartMS"] as? Int, name)
            XCTAssertEqual(base.activeWindowEndMS, window["measuredEndMS"] as? Int, name)
            XCTAssertEqual(base.activeWindowEndMS, window["endMS"] as? Int, name)

            let tracking = analysis["tracking"] as! [String: Any]
            XCTAssertEqual(base.tracking.ok, tracking["ok"] as? Bool, "\(name) tracking.ok")
            XCTAssertEqual(base.tracking.bestWrist == .left ? "l_wrist" : "r_wrist", tracking["bestWrist"] as? String, name)
            close(base.tracking.posePct, tracking["posePct"], "\(name) posePct")
            close(base.tracking.bestWristPct, tracking["bestWristPct"], "\(name) bestWristPct")
            close(base.tracking.bestWristGapS, tracking["bestWristGapS"], "\(name) bestWristGapS")
            let coverage = tracking["coverage"] as! [String: [String: Any]]
            for (side, key) in [(WristSide.left, "l_wrist"), (.right, "r_wrist")] {
                close(base.tracking.coverage(side).pctOfPose, coverage[key]!["pctOfPose"], "\(name) \(key) pctOfPose")
                close(base.tracking.coverage(side).longestGapS, coverage[key]!["longestGapS"], "\(name) \(key) gap")
            }

            let trace = analysis["trace"] as! [String: Any]
            let expectedPeriodWrist = (trace["periodWrist"] as? String).map { $0 == "l_wrist" ? WristSide.left : .right }
            XCTAssertEqual(base.selectedPeriodWrist, expectedPeriodWrist, "\(name) periodWrist")
            let wrists = trace["wrists"] as! [String: [String: Any]]
            for (side, key) in [(WristSide.left, "l_wrist"), (.right, "r_wrist")] {
                let actual = base.trace.wrist(side)
                let expected = wrists[key]!
                let smoothed = expected["smoothed"] as! [Any]
                XCTAssertEqual(actual.smoothed.count, smoothed.count, "\(name) \(key) smoothed length")
                for (index, value) in smoothed.enumerated() where index < actual.smoothed.count {
                    if let wanted = Self.number(value) {
                        guard abs(actual.smoothed[index] - wanted) <= Self.tolerance else {
                            XCTFail("\(name) \(key) smoothed[\(index)]: \(actual.smoothed[index]) vs \(wanted)")
                            break
                        }
                    } else if !actual.smoothed[index].isNaN {
                        XCTFail("\(name) \(key) smoothed[\(index)]: \(actual.smoothed[index]) vs null")
                        break
                    }
                }
                close(actual.periodFrames, expected["periodFrames"], "\(name) \(key) periodFrames")
                close(actual.periodicityStrength, expected["acStrength"], "\(name) \(key) acStrength")
                close(actual.signalStandardDeviation, expected["signalStd"], "\(name) \(key) signalStd")
                close(actual.prominence, expected["prominence"], "\(name) \(key) prominence")
                XCTAssertEqual(actual.distanceFrames, expected["distanceFrames"] as? Int, "\(name) \(key) distance")
                XCTAssertEqual(actual.peakIndices, expected["peaks"] as? [Int], "\(name) \(key) peaks")
            }

            // The pre-existing result fields and the new stroke set must agree.
            XCTAssertEqual(base.metrics.strokeCount, base.strokes.strokeCount, name)
            XCTAssertEqual(base.cycleRegime, base.strokes.cycleRegime, name)
        }
    }

    func testStrokesRateFlagsAndLiveMetricsMatchTheWebApp() throws {
        for testCase in Self.cases {
            let golden = try Golden(named: testCase.golden)
            let (_, base) = try golden.analyze(landmarks: testCase.landmarks)
            XCTAssertFalse(base.strokes.edited)
            compareDerived(base: base, strokes: base.strokes, expected: golden.root, name: testCase.golden)
        }
    }

    func testScriptedCorrectionsMatchTheWebApp() throws {
        var editsChecked = 0
        var kinds = Set<StrokeFlag.Kind>()
        for testCase in Self.cases {
            let golden = try Golden(named: testCase.golden)
            let (_, base) = try golden.analyze(landmarks: testCase.landmarks)
            for (index, edit) in (golden.root["edits"] as! [[String: Any]]).enumerated() {
                let added = (edit["addedMS"] as! [Any]).compactMap(Self.number)
                let removed = (edit["removedMS"] as! [Any]).compactMap(Self.number)
                let edited = StrokeEdits.apply(to: base.strokes, addedMS: added, removedMS: removed)
                compareDerived(base: base, strokes: edited, expected: edit, name: "\(testCase.golden) edit \(index)")
                kinds.formUnion(StrokeFlags.find(base: base, current: edited).map(\.kind))
                editsChecked += 1
            }
        }
        XCTAssertEqual(editsChecked, 30)
        // The scripted edits must exercise every kind of flag, or this proves little.
        XCTAssertEqual(kinds, [.gap, .short, .weak])
    }

    func testAnOldCorrectionOnAStrokeNowFoundIsNotCountedTwice() throws {
        let golden = try Golden(named: "extra_ios_ben.MOV")
        let (_, base) = try golden.analyze(landmarks: "web/ios/ios_ben.MOV.json")
        XCTAssertEqual(Array(base.strokes.strokeTimesMS.prefix(3)), [50, 1020, 1990])
        let edited = StrokeEdits.apply(to: base.strokes, addedMS: [1020, 2010], removedMS: [])
        XCTAssertEqual(edited, base.strokes, "nothing changed, so nothing is edited")
        // Without its lead-in strokes the swim starts where tracking does.
        let later = StrokeEdits.apply(to: base.strokes, addedMS: [], removedMS: [50, 1020])
        XCTAssertEqual(later.activeStartMS, Double(base.activeWindowStartMS))
    }

    func testDoubtingTheFirstPeakKeepsTheLeadIn() throws {
        let golden = try Golden(named: "extra_ios_ben.MOV")
        let (_, base) = try golden.analyze(landmarks: "web/ios/ios_ben.MOV.json")
        var configuration = FlagConfiguration.web
        configuration.weakProminenceRatio = 100
        let weak = StrokeFlags.find(base: base, current: base.strokes, configuration: configuration).filter { $0.kind == .weak }
        XCTAssertEqual(weak.first?.removeMS, [2960, 3940])
    }

    func testNoCorrectionsReturnsTheBaseUnchanged() throws {
        let golden = try Golden(named: "ben.MOV")
        let (_, base) = try golden.analyze(landmarks: "web/clips/ben.MOV.json")
        XCTAssertEqual(StrokeEdits.apply(to: base.strokes, addedMS: [], removedMS: []), base.strokes)
    }

    func testFlagIdsPrintNumbersAsJavaScriptDoes() {
        XCTAssertEqual(jsNumberString(3472), "3472")
        XCTAssertEqual(jsNumberString(3472.5), "3472.5")
        XCTAssertEqual(jsNumberString(0), "0")
        XCTAssertEqual(jsRound(2.5), 3)
        XCTAssertEqual(jsRound(-2.5), -2)
        XCTAssertEqual(jsRound(2.4999), 2)
    }

    // MARK: - Comparison

    private func compareDerived(base: StrokeAnalysisResult, strokes: StrokeSet, expected: [String: Any], name: String) {
        let s = expected["strokes"] as! [String: Any]
        XCTAssertEqual(strokes.edited, s["edited"] as? Bool, "\(name) edited")
        XCTAssertEqual(strokes.strokeCount, s["strokeCount"] as? Int, "\(name) strokeCount")
        XCTAssertEqual(strokes.cycleRegime, s["cycleRegime"] as? Bool, "\(name) cycleRegime")
        close(strokes.rateSpm, s["rateSpm"], "\(name) rateSpm")
        close(strokes.strokeIntervalS, s["strokeIntervalS"], "\(name) strokeIntervalS")
        close(strokes.activeStartMS, s["activeStartMS"], "\(name) activeStartMS")
        close(strokes.activeEndMS, s["activeEndMS"], "\(name) activeEndMS")
        closeList(strokes.strokeTimesMS, s["strokeTimesMS"], "\(name) strokeTimesMS")

        let events = s["events"] as! [[String: Any]]
        XCTAssertEqual(strokes.events.count, events.count, "\(name) event count")
        for (actual, wanted) in zip(strokes.events, events) {
            close(actual.tMS, wanted["tMS"], "\(name) event tMS")
            XCTAssertEqual(actual.contribution, wanted["contribution"] as? Int, "\(name) contribution")
            closeList(actual.strokeTimesMS, wanted["strokeTimesMS"], "\(name) event strokeTimesMS")
            let peaks = wanted["peaks"] as! [[String: Any]]
            XCTAssertEqual(actual.peaks.count, peaks.count, "\(name) peak count")
            for (peak, wantedPeak) in zip(actual.peaks, peaks) {
                XCTAssertEqual(peak.wrist == .left ? "l_wrist" : "r_wrist", wantedPeak["wrist"] as? String, name)
                XCTAssertEqual(peak.frameIndex, wantedPeak["frameIndex"] as? Int, name)
                XCTAssertEqual(peak.tMS, wantedPeak["tMS"] as? Int, name)
            }
        }

        let rate = StrokeRateSeries(strokes: strokes)
        let r = expected["rate"] as! [String: Any]
        let points = r["points"] as! [[String: Any]]
        XCTAssertEqual(rate.points.count, points.count, "\(name) rate point count")
        for (index, (actual, wanted)) in zip(rate.points, points).enumerated() {
            close(actual.tMS, wanted["tMS"], "\(name) rate[\(index)].tMS")
            close(actual.intervalS, wanted["intervalS"], "\(name) rate[\(index)].intervalS")
            close(actual.rateSpm, wanted["rateSpm"], "\(name) rate[\(index)].rateSpm")
            close(actual.smoothedRateSpm, wanted["smoothedRateSpm"], "\(name) rate[\(index)].smoothedRateSpm")
            XCTAssertEqual(actual.afterGap, wanted["afterGap"] as? Bool, "\(name) rate[\(index)].afterGap")
        }
        close(rate.variationPct, r["variationPct"], "\(name) variationPct")
        close(rate.minRateSpm, r["minRateSpm"], "\(name) minRateSpm")
        close(rate.maxRateSpm, r["maxRateSpm"], "\(name) maxRateSpm")
        close(rate.startRateSpm, r["startRateSpm"], "\(name) startRateSpm")
        close(rate.endRateSpm, r["endRateSpm"], "\(name) endRateSpm")
        close(rate.fadePct, r["fadePct"], "\(name) fadePct")

        let flags = StrokeFlags.find(base: base, current: strokes)
        let wantedFlags = expected["flags"] as! [[String: Any]]
        XCTAssertEqual(flags.map(\.id), wantedFlags.map { $0["id"] as! String }, "\(name) flag ids")
        for (flag, wanted) in zip(flags, wantedFlags) {
            XCTAssertEqual(flag.kind.rawValue, wanted["kind"] as? String, "\(name) \(flag.id) kind")
            close(flag.tMS, wanted["tMS"], "\(name) \(flag.id) tMS")
            close(flag.startMS, wanted["startMS"], "\(name) \(flag.id) startMS")
            close(flag.endMS, wanted["endMS"], "\(name) \(flag.id) endMS")
            XCTAssertEqual(flag.missing, (wanted["missing"] as? Int) ?? 0, "\(name) \(flag.id) missing")
            closeList(flag.suggestedMS, wanted["suggestedMS"] ?? [Any](), "\(name) \(flag.id) suggestedMS")
            closeList(flag.removeMS, wanted["removeMS"] ?? [Any](), "\(name) \(flag.id) removeMS")
            close(flag.strength, wanted["strength"], "\(name) \(flag.id) strength")
        }

        for sample in expected["live"] as! [[String: Any]] {
            let timeMS = Self.number(sample["timeMS"])!
            let live = LiveMetrics.at(timeMS: timeMS, strokes: strokes)
            XCTAssertEqual(live.final, sample["final"] as? Bool, "\(name) live@\(timeMS) final")
            XCTAssertEqual(live.strokeCount, sample["strokeCount"] as? Int, "\(name) live@\(timeMS) count")
            close(live.rateSpm, sample["rateSpm"], "\(name) live@\(timeMS) rateSpm")
            close(live.strokeIntervalS, sample["strokeIntervalS"], "\(name) live@\(timeMS) interval")
            close(live.swimTimeS, sample["swimTimeS"], "\(name) live@\(timeMS) swimTime")
        }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        return (value as? NSNumber)?.doubleValue
    }

    /// Numbers within tolerance; a JSON null must be nil and the reverse.
    private func close(_ actual: Double?, _ wanted: Any?, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        switch (actual, Self.number(wanted)) {
        case (nil, nil):
            return
        case let (a?, w?):
            XCTAssertEqual(a, w, accuracy: Self.tolerance, message, file: file, line: line)
        default:
            XCTFail("\(message): \(String(describing: actual)) vs \(String(describing: wanted))", file: file, line: line)
        }
    }

    private func closeList(_ actual: [Double], _ wanted: Any?, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let list = (wanted as? [Any] ?? []).compactMap(Self.number)
        XCTAssertEqual(actual.count, list.count, "\(message) count", file: file, line: line)
        for (a, w) in zip(actual, list) {
            XCTAssertEqual(a, w, accuracy: Self.tolerance, message, file: file, line: line)
        }
    }
}

private struct Golden {
    let root: [String: Any]

    init(named name: String) throws {
        let data = try FixtureLoader.data(named: "web/\(name).golden.json")
        root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    func analyze(landmarks: String) throws -> (LandmarkFixture, StrokeAnalysisResult) {
        let fixture = try FixtureLoader.decode(LandmarkFixture.self, named: landmarks)
        XCTAssertEqual(fixture.fps, root["fps"] as? Double)
        let result = try StrokeAnalysisEngine().analyze(frames: fixture.frames, fps: fixture.fps)
        return (fixture, result)
    }
}
