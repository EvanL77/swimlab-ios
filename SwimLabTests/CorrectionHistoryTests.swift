import AnalysisEngine
import Foundation
import Testing
@testable import SwimLab

/// Phase 4 of UI_PLAN.md: every correction is one entry in the session's
/// history, and undoing any single one restores exactly what the screen
/// showed without it: count, ticks (stroke times and their sources) and the
/// rate chart.
@MainActor
@Suite struct CorrectionHistoryTests {
    /// Everything the screen draws from the corrected result.
    private struct Shown: Equatable {
        let strokes: StrokeSet?
        let rate: StrokeRateSeries?
        let flagIDs: [String]
        let addedMS: [Double]
        let removedMS: [Double]
        let keptMS: [Double]
        let status: SwimSession.ReviewStatus

        @MainActor init(_ session: SwimSession) {
            strokes = session.strokes
            rate = session.rate
            flagIDs = session.flags.map(\.id)
            addedMS = session.addedMS.sorted()
            removedMS = session.removedMS.sorted()
            keptMS = session.keptMS.sorted()
            status = session.reviewStatus
        }
    }

    static let cases = SessionRegressionTests.cases.filter(\.hasFlags)

    /// Answers every flag, alternating the answer so adds, removes and keeps
    /// all occur, then adds and removes one stroke by hand.
    private func correctEverything(_ session: SwimSession, snapshots: inout [Shown]) {
        session.openReview()
        var yes = true
        var answered = 0
        while session.currentFlag != nil, answered < 20 {
            snapshots.append(Shown(session))
            session.answerFlag(yes: yes)
            yes.toggle()
            answered += 1
        }
        guard let strokes = session.strokes, strokes.strokeTimesMS.count >= 2 else { return }
        let times = strokes.strokeTimesMS
        snapshots.append(Shown(session))
        session.addStroke(atMS: (times[0] + times[1]) / 2)
        snapshots.append(Shown(session))
        session.removeStroke(atMS: times.last!)
    }

    @Test(arguments: cases)
    func undoingTheLatestCorrectionRestoresTheScreenBeforeIt(_ testCase: GoldenCase) throws {
        let session = SwimSession()
        session.show(try testCase.load().analysis, videoURL: nil)
        var snapshots: [Shown] = []
        correctEverything(session, snapshots: &snapshots)
        #expect(session.history.count == snapshots.count, "\(testCase.golden) one entry per correction")

        // Take them back one at a time, newest first.
        for expected in snapshots.reversed() {
            let latest = try #require(session.history.last)
            session.undo(latest)
            #expect(Shown(session) == expected, "\(testCase.golden) after undoing \(latest.label)")
        }
        #expect(!session.hasEdits)
        #expect(session.strokes == session.analysis?.base.strokes)
    }

    @Test(arguments: cases)
    func undoingAnyOneCorrectionMatchesNeverHavingMadeIt(_ testCase: GoldenCase) throws {
        let analysis = try testCase.load().analysis
        let session = SwimSession()
        session.show(analysis, videoURL: nil)
        var snapshots: [Shown] = []
        correctEverything(session, snapshots: &snapshots)
        let history = session.history

        for (index, left) in history.enumerated() {
            let trial = SwimSession()
            trial.show(analysis, videoURL: nil)
            var others: [Shown] = []
            correctEverything(trial, snapshots: &others)
            trial.undo(trial.history[index])

            // The same history without that entry, added up by the engine's
            // own edit call.
            let rest = history.enumerated().filter { $0.offset != index }.map(\.element)
            let totals = Correction.totals(of: rest)
            let expected = StrokeEdits.apply(to: analysis.base.strokes, addedMS: totals.addedMS, removedMS: totals.removedMS)
            #expect(trial.strokes == expected, "\(testCase.golden) without \(left.label) at \(left.atMS)")
            #expect(trial.rate == StrokeRateSeries(strokes: expected), "\(testCase.golden) rate without \(left.label)")
            let flags = StrokeFlags.find(base: analysis.base, current: expected).filter { !totals.dismissed.contains($0.id) }
            #expect(trial.flags.map(\.id) == flags.map(\.id), "\(testCase.golden) flags without \(left.label)")
        }
    }

    @Test func reviewStatusFollowsTheAnswers() throws {
        let testCase = try #require(Self.cases.first)
        let session = SwimSession()
        session.show(try testCase.load().analysis, videoURL: nil)
        let open = session.flags.count
        #expect(session.reviewStatus == .open(open))
        session.openReview()
        while session.currentFlag != nil { session.answerFlag(yes: true) }
        #expect(session.reviewStatus == .reviewed)
        session.undoAllEdits()
        #expect(session.reviewStatus == .open(open))
    }

    @Test func historyTotalsCancelAnAddThatIsRemoved() {
        let history = [
            Correction(id: 0, action: .add([1000, 2000]), atMS: 1500, fromReview: true),
            Correction(id: 1, action: .remove([2000, 3000]), atMS: 2500, fromReview: false),
            Correction(id: 2, action: .keep(flagID: "weak:4000", timesMS: [4000]), atMS: 4000, fromReview: true),
        ]
        let totals = Correction.totals(of: history)
        #expect(totals.addedMS == [1000])
        // 2000 too, in case the counter has since found that stroke itself.
        #expect(totals.removedMS == [2000, 3000])
        #expect(totals.dismissed == ["weak:4000"])
        #expect(totals.keptMS == [4000])
    }
}
