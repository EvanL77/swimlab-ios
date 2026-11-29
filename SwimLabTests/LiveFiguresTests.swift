import AnalysisEngine
import Foundation
import Testing
@testable import SwimLab

/// Phase 3 of UI_PLAN.md: the live block shows figures that depend only on
/// the playhead time and the current strokes, so scrubbing backward lands on
/// the same figures as playing forward to that time.
@MainActor
@Suite struct LiveFiguresTests {
    /// Clips with enough strokes for a rate.
    static let cases = SessionRegressionTests.cases.filter { (SessionRegressionTests.expectedCounts[$0.golden] ?? 0) >= 3 }

    /// Playback ticks at 60 Hz from the start to `timeMS`, keeping the last
    /// figures shown, as the screen would while playing.
    private func playForward(to timeMS: Double, strokes: StrokeSet) -> LiveFigures {
        var shown = LiveFigures.at(timeMS: 0, strokes: strokes)
        var t = 0.0
        while t < timeMS {
            t = min(t + 1000 / 60, timeMS)
            shown = LiveFigures.at(timeMS: t, strokes: strokes)
        }
        return shown
    }

    @Test(arguments: cases)
    func scrubbingBackwardMatchesPlayingForward(_ testCase: GoldenCase) throws {
        let session = SwimSession()
        session.show(try testCase.load().analysis, videoURL: nil)
        let strokes = try #require(session.strokes)
        let endMS = strokes.activeEndMS + 2000

        // Seeded, so a failure reproduces.
        var generator = SeededGenerator(seed: 0x5EED)
        let times = (0..<25).map { _ in Double.random(in: 0...endMS, using: &generator) }
        // Visit the times out of order: forward and backward jumps alike.
        for timeMS in times {
            let jumped = LiveFigures.at(timeMS: timeMS, strokes: strokes)
            #expect(jumped == playForward(to: timeMS, strokes: strokes), "\(testCase.golden) at \(timeMS) ms")
        }
    }

    @Test(arguments: cases)
    func figuresAgreeWithTheEngine(_ testCase: GoldenCase) throws {
        let session = SwimSession()
        session.show(try testCase.load().analysis, videoURL: nil)
        let strokes = try #require(session.strokes)
        let times = strokes.strokeTimesMS
        let name = testCase.golden

        // Before the first stroke: nothing counted, no rate.
        let before = LiveFigures.at(timeMS: times[0] - 1, strokes: strokes)
        #expect(before.phase == .before, "\(name)")
        #expect(before.strokeCount == 0 && before.rateSpm == nil && before.lastIntervalS == nil, "\(name)")

        // Mid-swim, just after each stroke: count and interval line up with the
        // stroke times, and the current rate is the engine's.
        for index in 1..<times.count where times[index] + 1 < strokes.activeEndMS {
            let timeMS = times[index] + 1
            let figures = LiveFigures.at(timeMS: timeMS, strokes: strokes)
            let live = LiveMetrics.at(timeMS: timeMS, strokes: strokes)
            #expect(figures.strokeCount == index + 1, "\(name) count after stroke \(index + 1)")
            #expect(figures.strokeCount == live.strokeCount, "\(name)")
            #expect(figures.rateSpm == live.rateSpm.flatMap { $0 == 0 ? nil : $0 }, "\(name) rate")
            #expect(figures.swimTimeS == live.swimTimeS, "\(name) swim time")
            let last = try #require(figures.lastIntervalS)
            #expect(abs(last - (times[index] - times[index - 1]) / 1000) < 1e-9, "\(name) last interval")
            if let average = figures.averageRateSpm {
                #expect(average > 0 && average.isFinite, "\(name) average")
            }
        }

        // After the swim: every stroke, the clip's own average, marked final.
        let after = LiveFigures.at(timeMS: strokes.activeEndMS + 1, strokes: strokes)
        #expect(after.phase == .final, "\(name)")
        #expect(after.strokeCount == strokes.strokeCount, "\(name) final count")
        #expect(after.averageRateSpm == strokes.rateSpm, "\(name) final average is the clip's")
    }

    @Test(arguments: cases)
    func currentRatePointFollowsThePlayhead(_ testCase: GoldenCase) throws {
        let session = SwimSession()
        session.show(try testCase.load().analysis, videoURL: nil)
        let rate = try #require(session.rate)
        guard let first = rate.points.first else { return }
        #expect(LiveFigures.currentRatePoint(timeMS: first.tMS - 1, in: rate) == nil)
        for (index, point) in rate.points.enumerated() {
            #expect(LiveFigures.currentRatePoint(timeMS: point.tMS, in: rate) == index, "\(testCase.golden)")
        }
    }

    @Test(arguments: SessionRegressionTests.cases)
    func trackingQualityFollowsTheWarning(_ testCase: GoldenCase) throws {
        let base = try testCase.load().analysis.base
        let quality = TrackingQuality(base)
        // Green exactly when the engine raises no warning on the uncorrected count.
        #expect((quality == .good) == !base.isWarned(), "\(testCase.golden)")
        #expect((quality == .poor) == !base.tracking.ok, "\(testCase.golden)")
    }

    /// Phase 5: VoiceOver reads the count and the rate first, in words, at
    /// every point of the swim.
    @Test(arguments: cases)
    func voiceOverReadsCountAndRate(_ testCase: GoldenCase) throws {
        let session = SwimSession()
        session.show(try testCase.load().analysis, videoURL: nil)
        let strokes = try #require(session.strokes)
        for timeMS in [0, strokes.strokeTimesMS[strokes.strokeTimesMS.count / 2] + 1, strokes.activeEndMS + 1] {
            let figures = LiveFigures.at(timeMS: timeMS, strokes: strokes)
            let spoken = figures.spokenSummary(review: session.reviewStatus)
            #expect(spoken.hasPrefix("\(figures.strokeCount) of \(strokes.strokeCount) strokes"), "\(testCase.golden): \(spoken)")
            if let rate = figures.rateSpm {
                #expect(spoken.contains("\(Format.fixed(rate, 0)) strokes per minute"), "\(testCase.golden): \(spoken)")
            } else {
                #expect(spoken.contains("no stroke rate yet"), "\(testCase.golden): \(spoken)")
            }
        }
    }
}

/// SplitMix64: a small repeatable generator for test inputs.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
