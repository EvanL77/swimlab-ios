import AnalysisEngine
import Foundation
import Testing
@testable import SwimLab

/// Phase 6 of UI_PLAN.md: a saved clip reopens, after a restart, with the same
/// count, corrections, flags and review state, and without tracking again.
/// Rename and delete last; a recount is shown rather than hidden; a failed
/// save still shows the result.
@MainActor
@Suite struct ClipLibraryTests {
    /// What the result screen draws, for comparing before and after a reopen.
    private struct Shown: Equatable {
        let strokes: StrokeSet?
        let rate: StrokeRateSeries?
        let flagIDs: [String]
        let history: [Correction]
        let keptMS: [Double]
        let estimatedMS: [Double]
        let status: SwimSession.ReviewStatus
        let frameCount: Int

        @MainActor init(_ session: SwimSession) {
            strokes = session.strokes
            rate = session.rate
            flagIDs = session.flags.map(\.id)
            history = session.history
            keptMS = session.keptMS.sorted()
            estimatedMS = session.estimatedMS
            status = session.reviewStatus
            frameCount = session.analysis?.extraction.frames.count ?? 0
        }
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ClipLibraryTests-\(UUID().uuidString)", isDirectory: true)
    }

    /// A stand-in for the imported video: the library only moves the file.
    private func fakeVideo(named name: String) throws -> PickedVideo {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipLibraryTests-videos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(UUID().uuidString).mov")
        try Data("not a real video".utf8).write(to: url)
        return PickedVideo(url: url, displayName: name)
    }

    /// Answers every flag, alternating yes and no, then adds a stroke by hand.
    private func correct(_ session: SwimSession) {
        session.openReview()
        var yes = false
        var answered = 0
        while session.currentFlag != nil, answered < 20 {
            session.answerFlag(yes: yes)
            yes.toggle()
            answered += 1
        }
        session.closeReview()
        if let times = session.strokes?.strokeTimesMS, times.count >= 2 {
            session.addStroke(atMS: (times[0] + times[1]) / 2)
        }
    }

    @Test(arguments: SessionRegressionTests.cases)
    func savedClipReopensAsItWasAfterARestart(_ testCase: GoldenCase) throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let analysis = try testCase.load().analysis

        let store = ClipStore(root: root)
        let session = SwimSession(store: store)
        session.adopt(analysis, videoAt: try fakeVideo(named: testCase.golden))
        #expect(session.saveError == nil, "\(testCase.golden): \(session.saveError ?? "")")
        let id = try #require(session.clipID)
        correct(session)
        let before = Shown(session)

        // A restart: a new store reads the folder, a new session opens the clip.
        let reread = ClipStore(root: root)
        let meta = try #require(reread.clips.first)
        #expect(reread.clips.count == 1)
        #expect(meta.id == id)
        #expect(meta.name == testCase.golden)
        #expect(meta.savedCount == before.strokes?.strokeCount, "\(testCase.golden) saved count")
        #expect(meta.review == before.status, "\(testCase.golden) saved review state")
        #expect(FileManager.default.fileExists(atPath: reread.videoURL(for: meta).path), "video moved into the clip")

        let reopened = SwimSession(store: reread)
        reopened.open(meta.id)
        #expect(!reopened.isTracking)
        #expect(reopened.clipScreen == .result)
        #expect(reopened.fileName == testCase.golden)
        #expect(reopened.recountNotice == nil, "\(testCase.golden): \(reopened.recountNotice ?? "")")
        #expect(Shown(reopened) == before, "\(testCase.golden) reopens identically")

        // Corrections made after reopening carry on from the saved history.
        if let last = reopened.history.last {
            reopened.undo(last)
            let again = SwimSession(store: ClipStore(root: root))
            again.open(meta.id)
            #expect(again.history == reopened.history, "\(testCase.golden) undo after reopen is saved")
            #expect(again.strokes == reopened.strokes)
        }
    }

    @Test func renameAndDeleteLast() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let testCase = SessionRegressionTests.cases[0]
        let store = ClipStore(root: root)
        let session = SwimSession(store: store)
        session.adopt(try testCase.load().analysis, videoAt: try fakeVideo(named: "first"))
        let first = try #require(session.clipID)
        session.adopt(try testCase.load().analysis, videoAt: try fakeVideo(named: "second"))
        #expect(session.clipID == first, "Track again keeps the same clip")
        session.closeClip()
        session.adopt(try testCase.load().analysis, videoAt: try fakeVideo(named: "second"))
        let second = try #require(session.clipID)
        #expect(store.clips.map(\.name) == ["second", "first"], "newest first")

        session.rename(to: "  Monday 200 free  ")
        #expect(session.fileName == "Monday 200 free")
        try store.rename(first, to: "Warm-up")
        #expect(ClipStore(root: root).clips.map(\.name) == ["Monday 200 free", "Warm-up"])

        // Deleting the open clip closes it.
        try session.deleteClip(second)
        #expect(session.clipScreen == nil)
        #expect(session.clipID == nil)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: second).path))
        #expect(ClipStore(root: root).clips.map(\.id) == [first])
    }

    @Test func aChangedCountIsShownNotHidden() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ClipStore(root: root)
        let session = SwimSession(store: store)
        session.adopt(try SessionRegressionTests.cases[0].load().analysis, videoAt: try fakeVideo(named: "clip"))
        let id = try #require(session.clipID)
        let count = try #require(session.strokes?.strokeCount)

        // As if an older engine had counted one more.
        try store.saveEdits(of: id, history: [], count: count + 1, averageRateSpm: nil, review: .none)
        let reopened = SwimSession(store: ClipStore(root: root))
        reopened.open(id)
        let notice = try #require(reopened.recountNotice)
        #expect(notice.contains("\(count + 1) when saved") && notice.contains("\(count) now"))
        // Shown once: the clip is saved with its new count.
        #expect(ClipStore(root: root).clips.first?.savedCount == count)
    }

    @Test func aFailedSaveStillShowsTheResult() throws {
        // A file where the library folder should be: nothing can be saved.
        let root = temporaryRoot()
        try Data().write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let video = try fakeVideo(named: "clip")
        let session = SwimSession(store: ClipStore(root: root))
        session.adopt(try SessionRegressionTests.cases[0].load().analysis, videoAt: video)
        #expect(session.saveError != nil)
        #expect(session.clipID == nil)
        #expect(session.clipScreen == .result)
        #expect(session.strokes != nil)
        #expect(FileManager.default.fileExists(atPath: video.url.path), "the video stays where it was")
    }
}
