import AnalysisEngine
import Foundation
import Testing
@testable import SwimLab

/// Phase 0 of UI_PLAN.md: guardrails for the UI redesign. The engine's own
/// `WebGoldenTests` prove the engine matches the web. These prove the app
/// layer the views read from (`SwimSession`) shows exactly what the engine
/// computed, and that the review flow applies corrections the way the engine
/// defines them. A redesign that changes a count, a flag or a live figure
/// fails here.
@MainActor
@Suite struct SessionRegressionTests {
    /// The same fifteen landmark files and golden files as `WebGoldenTests`.
    static let cases: [GoldenCase] = [
        .init("ben_landmarks", "ben_landmarks.json"),
        .init("jcc_v2_landmarks", "jcc_v2_landmarks.json"),
        .init("yt_short_closeup_landmarks", "yt_short_closeup_landmarks.json"),
        .init("ben.MOV", "web/clips/ben.MOV.json"),
        .init("jcc_v2.mov", "web/clips/jcc_v2.mov.json"),
        .init("ben2.MOV", "web/clips/ben2.MOV.json"),
        .init("evan2.MOV", "web/clips/evan2.MOV.json"),
        .init("yt_short.mp4", "web/clips/yt_short.mp4.json"),
        .init("wiffen.mov", "web/clips/wiffen.mov.json"),
        .init("ncaa.MOV", "web/clips/ncaa.MOV.json"),
        .init("1500.mov", "web/clips/1500.mov.json"),
        .init("100.mov", "web/clips/100.mov.json"),
        .init("50.mov", "web/clips/50.mov.json"),
        .init("extra_ios_ben.MOV", "web/ios/ios_ben.MOV.json"),
        .init("extra_ios_jcc_v2.mov", "web/ios/ios_jcc_v2.mov.json"),
    ]

    /// Stroke counts before any correction, written out so a change is
    /// visible in review and not only as a golden-file diff.
    static let expectedCounts: [String: Int] = [
        "ben_landmarks": 12, "jcc_v2_landmarks": 8, "yt_short_closeup_landmarks": 13,
        "ben.MOV": 12, "jcc_v2.mov": 10, "ben2.MOV": 12, "evan2.MOV": 9,
        "yt_short.mp4": 11, "wiffen.mov": 8, "ncaa.MOV": 3, "1500.mov": 2,
        "100.mov": 1, "50.mov": 1, "extra_ios_ben.MOV": 12, "extra_ios_jcc_v2.mov": 12,
    ]

    @Test func everyCaseHasAnExpectedCount() {
        #expect(Set(Self.cases.map(\.golden)) == Set(Self.expectedCounts.keys))
    }

    // MARK: - What the screen shows

    @Test(arguments: cases)
    func sessionShowsTheEngineResult(_ testCase: GoldenCase) throws {
        let loaded = try testCase.load()
        let session = SwimSession()
        session.show(loaded.analysis, videoURL: nil)
        let golden = loaded.golden
        let name = testCase.golden

        let strokes = try #require(session.strokes, "\(name)")
        let goldenStrokes = golden["strokes"] as! [String: Any]
        #expect(strokes.strokeCount == Self.expectedCounts[name], "\(name) count")
        #expect(strokes.strokeCount == goldenStrokes["strokeCount"] as? Int, "\(name) count vs golden")
        #expect(strokes.cycleRegime == goldenStrokes["cycleRegime"] as? Bool, "\(name) regime")
        #expect(!strokes.edited, "\(name) edited")
        expectClose(strokes.rateSpm, goldenStrokes["rateSpm"], "\(name) rate")
        expectList(strokes.strokeTimesMS, goldenStrokes["strokeTimesMS"], "\(name) stroke times")
        #expect(strokes == loaded.analysis.base.strokes, "\(name) session strokes are the engine's")

        // Rate chart series.
        let rate = try #require(session.rate, "\(name) rate series")
        let goldenRate = golden["rate"] as! [String: Any]
        let points = goldenRate["points"] as! [[String: Any]]
        #expect(rate.points.count == points.count, "\(name) rate points")
        for (point, wanted) in zip(rate.points, points) {
            expectClose(point.tMS, wanted["tMS"], "\(name) rate point tMS")
            expectClose(point.smoothedRateSpm, wanted["smoothedRateSpm"], "\(name) rate point")
        }
        expectClose(rate.variationPct, goldenRate["variationPct"], "\(name) variation")
        expectClose(rate.fadePct, goldenRate["fadePct"], "\(name) fade")

        // Review flags.
        let goldenFlags = (golden["flags"] as! [[String: Any]]).map { $0["id"] as! String }
        #expect(session.flags.map(\.id) == goldenFlags, "\(name) flags")

        // Warning state.
        let goldenAnalysis = golden["analysis"] as! [String: Any]
        #expect(session.isWarned == goldenAnalysis["warned"] as? Bool, "\(name) warned")

        // Live figures, sampled by the web along the clip, from the strokes
        // the session holds.
        for sample in golden["live"] as! [[String: Any]] {
            let timeMS = number(sample["timeMS"])!
            let live = LiveMetrics.at(timeMS: timeMS, strokes: strokes)
            #expect(live.strokeCount == sample["strokeCount"] as? Int, "\(name) live count @\(timeMS)")
            #expect(live.final == sample["final"] as? Bool, "\(name) live final @\(timeMS)")
            expectClose(live.rateSpm, sample["rateSpm"], "\(name) live rate @\(timeMS)")
            expectClose(live.swimTimeS, sample["swimTimeS"], "\(name) live swim time @\(timeMS)")
        }
    }

    // MARK: - Review through the session

    /// Answers every flag one way through the review flow and checks the
    /// session's strokes against the engine's `StrokeEdits` applied
    /// independently; then Undo all must restore the uncorrected result.
    @Test(arguments: cases.filter { $0.hasFlags }, [true, false])
    func reviewAppliesCorrectionsAsTheEngineDefines(_ testCase: GoldenCase, answer: Bool) throws {
        let loaded = try testCase.load()
        let base = loaded.analysis.base
        let session = SwimSession()
        session.show(loaded.analysis, videoURL: nil)
        let name = "\(testCase.golden) answer \(answer)"
        let initialFlags = session.flags.map(\.id)
        #expect(!initialFlags.isEmpty, "\(name) has flags")

        session.toggleEditMode()
        session.startReview()
        var added: [Double] = []
        var removed: [Double] = []
        var answered = 0
        while let flag = session.currentFlag, answered < 20 {
            if flag.kind == .gap, answer {
                added.append(contentsOf: flag.suggestedMS)
            } else if flag.kind != .gap, !answer {
                for time in flag.removeMS {
                    if let index = added.firstIndex(of: time) { added.remove(at: index) } else { removed.append(time) }
                }
            }
            session.answerFlag(yes: answer)
            answered += 1

            let expected = StrokeEdits.apply(to: base.strokes, addedMS: added, removedMS: removed)
            #expect(session.strokes == expected, "\(name) after answer \(answered)")
            #expect(session.rate == StrokeRateSeries(strokes: expected), "\(name) rate after answer \(answered)")
            #expect(session.addedMS.sorted() == added.sorted() && session.removedMS.sorted() == removed.sorted(), "\(name) edit lists")
        }
        #expect(answered > 0 && answered < 20, "\(name) review terminates")
        #expect(session.currentFlag == nil, "\(name) no flag left open")

        session.undoAllEdits()
        #expect(session.strokes == base.strokes, "\(name) undo all restores strokes")
        #expect(session.flags.map(\.id) == initialFlags, "\(name) undo all restores flags")
        #expect(!session.hasEdits, "\(name) no edits after undo all")
    }

    /// With review off (viewing mode), answering does nothing: a fresh result
    /// cannot change its count by accident.
    @Test func viewingModeCannotChangeTheCount() throws {
        let testCase = try #require(Self.cases.first { $0.hasFlags })
        let loaded = try testCase.load()
        let session = SwimSession()
        session.show(loaded.analysis, videoURL: nil)
        session.startReview()
        #expect(session.currentFlag == nil)
        session.answerFlag(yes: false)
        session.answerFlag(yes: true)
        session.addStrokeAtPlayhead()
        session.removeStrokeAtPlayhead()
        #expect(session.strokes == loaded.analysis.base.strokes)
        #expect(!session.hasEdits)
    }
}

// MARK: - Fixtures

struct GoldenCase: Sendable, CustomTestStringConvertible {
    let golden: String
    let landmarks: String

    init(_ golden: String, _ landmarks: String) {
        self.golden = golden
        self.landmarks = landmarks
    }

    var testDescription: String { golden }

    /// The engine's fixture folder, read in place: tests run in the Simulator
    /// on this Mac, so the repository path is reachable.
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Packages/AnalysisEngine/Tests/AnalysisEngineTests/Fixtures")

    var hasFlags: Bool {
        guard let golden = try? Self.json(at: Self.fixtures.appendingPathComponent("web/\(golden).golden.json")) else { return false }
        return !(golden["flags"] as! [Any]).isEmpty
    }

    @MainActor
    func load() throws -> (analysis: SwimSession.Analysis, golden: [String: Any]) {
        let golden = try Self.json(at: Self.fixtures.appendingPathComponent("web/\(golden).golden.json"))
        let data = try Data(contentsOf: Self.fixtures.appendingPathComponent(landmarks))
        let fixture = try JSONDecoder().decode(Fixture.self, from: data)
        let extraction = PoseExtractionResult(
            videoName: fixture.video,
            fps: fixture.fps,
            width: fixture.width,
            height: fixture.height,
            durationS: Double(fixture.frames.last?.tMS ?? 0) / 1000,
            frames: fixture.frames
        )
        let base = try StrokeAnalysisEngine().analyze(frames: fixture.frames, fps: fixture.fps)
        return (SwimSession.Analysis(extraction: extraction, base: base), golden)
    }

    private static func json(at url: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    private struct Fixture: Decodable {
        let video: String
        let fps: Double
        let width: Int
        let height: Int
        let frames: [LandmarkFrame]
    }
}

// MARK: - Comparison

private let tolerance = 1e-6

private func number(_ value: Any?) -> Double? {
    guard let value, !(value is NSNull) else { return nil }
    return (value as? NSNumber)?.doubleValue
}

private func expectClose(_ actual: Double?, _ wanted: Any?, _ message: String, sourceLocation: SourceLocation = #_sourceLocation) {
    switch (actual, number(wanted)) {
    case (nil, nil):
        return
    case let (a?, w?):
        #expect(abs(a - w) <= tolerance, "\(message): \(a) vs \(w)", sourceLocation: sourceLocation)
    default:
        Issue.record("\(message): \(String(describing: actual)) vs \(String(describing: wanted))", sourceLocation: sourceLocation)
    }
}

private func expectList(_ actual: [Double], _ wanted: Any?, _ message: String, sourceLocation: SourceLocation = #_sourceLocation) {
    let list = (wanted as? [Any] ?? []).compactMap(number)
    #expect(actual.count == list.count, "\(message) count", sourceLocation: sourceLocation)
    for (a, w) in zip(actual, list) {
        #expect(abs(a - w) <= tolerance, "\(message): \(a) vs \(w)", sourceLocation: sourceLocation)
    }
}
