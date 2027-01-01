import AnalysisEngine
import AVFoundation
import Observation
import SwiftUI
import UIKit

enum OverlayMode: String, CaseIterable, Identifiable {
    case off, arms, full

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .arms: "Arms"
        case .full: "Full pose"
        }
    }
}

/// Everything the screen shows for one clip. It holds what the web page keeps
/// in `lastResult` and `edits`: the frames, the base analysis, the strokes
/// added and removed, the dismissed flags, and the strokes, rate series and
/// flags derived from them. Every view reads from here, so a correction
/// updates everything at once, as `applyEdits` does on the web.
@MainActor
@Observable
final class SwimSession {
    struct Analysis {
        let extraction: PoseExtractionResult
        /// The analysis as computed; corrections never change it.
        let base: StrokeAnalysisResult
    }

    // MARK: Video and tracking

    private(set) var video: PickedVideo?
    private(set) var isLoadingVideo = false
    /// True once the chosen video has been read and can be tracked.
    private(set) var canAnalyze = false
    private(set) var isTracking = false
    private(set) var progress: (done: Int, total: Int) = (0, 0)
    /// Why the chosen video could not be read. Shown on Home.
    var errorMessage: String?
    /// Why tracking failed. Shown on the tracking screen, with Try again.
    private(set) var trackingError: String?

    // MARK: Result

    private(set) var analysis: Analysis?
    /// The base analysis with the swimmer's corrections applied.
    private(set) var strokes: StrokeSet?
    private(set) var rate: StrokeRateSeries?
    private(set) var flags: [StrokeFlag] = []
    private(set) var exportURL: URL?

    // MARK: Review
    // Doubtful spots are put to the swimmer in the review sheet, one at a
    // time; strokes can also be added or removed by hand from the Strokes
    // tab. Every change is one entry in `history`, and each can be undone on
    // its own. Nothing changes the count except those explicit actions.

    private(set) var history: [Correction] = []
    /// The history added up: what the engine's edit call and the flag filter
    /// take. Kept stored, as it is read every frame by the timeline.
    private(set) var addedMS: [Double] = []
    private(set) var removedMS: [Double] = []
    private(set) var dismissed: Set<String> = []
    /// Strokes the swimmer looked at in review and kept as counted.
    private(set) var keptMS: [Double] = []
    /// Second strokes of a cycle placed by estimate in the analysis. Taken
    /// from the base, as the engine's corrected set no longer marks them.
    private(set) var estimatedMS: [Double] = []
    /// The review sheet is open.
    private(set) var reviewing = false
    private(set) var reviewIndex = 0
    @ObservationIgnored private var nextCorrectionID = 0
    /// What review changed on the player, put back when it closes.
    @ObservationIgnored private var beforeReview: (speed: Double, overlay: OverlayMode)?

    var overlayMode: OverlayMode = .off
    let playback = PlaybackController()

    // MARK: Library
    // Every tracked clip is saved when tracking finishes, and its corrections
    // as they are made. Without a store (tests of the screen state) nothing
    // is written.

    let store: ClipStore?
    /// The saved clip on screen.
    private(set) var clipID: UUID?
    /// Its name in the library, once saved; renaming changes this.
    private(set) var clipName: String?
    /// Why the clip could not be saved; the result is still shown.
    private(set) var saveError: String?
    /// Set when a reopened clip counts differently from when it was saved.
    private(set) var recountNotice: String?

    init(store: ClipStore? = nil) {
        self.store = store
    }

    @ObservationIgnored private var trackingTask: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<Analysis, Error>?
    @ObservationIgnored private var trackingGeneration = 0
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    var fileName: String { clipName ?? video?.displayName ?? "" }

    /// The screen past Home that the current state calls for, if any.
    enum ClipScreen: Equatable {
        case loading, tracking, failed, result
    }

    var clipScreen: ClipScreen? {
        if isLoadingVideo { return .loading }
        if isTracking { return .tracking }
        if trackingError != nil { return .failed }
        if analysis != nil { return .result }
        return nil
    }
    var hasEdits: Bool { !history.isEmpty }

    /// How far review has got, for the count's caption and the review button.
    enum ReviewStatus: Equatable, Codable {
        /// Nothing was doubtful and nothing was changed.
        case none
        case open(Int)
        /// Every doubtful spot has been answered.
        case reviewed
    }

    var reviewStatus: ReviewStatus {
        if !flags.isEmpty { return .open(flags.count) }
        return history.contains(where: \.fromReview) ? .reviewed : .none
    }

    /// Whether the count carries a warning, as the web page decides it.
    var isWarned: Bool {
        guard let analysis else { return false }
        return analysis.base.isWarned(for: strokes)
    }

    // MARK: - Choosing a video

    func beginLoadingVideo() {
        errorMessage = nil
        isLoadingVideo = true
    }

    func failLoadingVideo(named name: String?) {
        isLoadingVideo = false
        errorMessage = Self.loadFailure(name)
    }

    static func loadFailure(_ name: String?) -> String {
        "Could not load \(name.map { "“\($0)”" } ?? "that video"). The file may be missing, unsupported, or still downloading."
    }

    /// Takes a new video: clears the previous result, deletes the previous
    /// copy, and starts tracking once the file proves readable.
    func setVideo(_ picked: PickedVideo) async {
        resetForNewVideo()
        video?.deleteCopy()
        video = picked
        isLoadingVideo = true
        defer { if video == picked { isLoadingVideo = false } }

        let asset = AVURLAsset(url: picked.url)
        do {
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let duration = try await asset.load(.duration).seconds
            let playable = try await asset.load(.isPlayable)
            guard video == picked else { return }
            guard !tracks.isEmpty, playable, duration.isFinite, duration > 0 else {
                errorMessage = Self.loadFailure(picked.displayName)
                return
            }
            canAnalyze = true
            analyze()
        } catch {
            guard video == picked else { return }
            errorMessage = Self.loadFailure(picked.displayName)
        }
    }

    private func resetForNewVideo() {
        cancelTracking()
        clipID = nil
        clipName = nil
        saveError = nil
        recountNotice = nil
        errorMessage = nil
        trackingError = nil
        analysis = nil
        strokes = nil
        rate = nil
        flags = []
        exportURL = nil
        canAnalyze = false
        playback.unload()
    }

    // MARK: - Tracking

    func analyze() {
        guard let video, canAnalyze, !isTracking else { return }
        errorMessage = nil
        trackingError = nil
        // A previous result of this video stays until the new run replaces
        // it, so cancelling Track again returns to it. A new video has
        // already cleared it in `setVideo`.
        playback.pause()
        isTracking = true
        progress = (0, 0)
        holdAwake(true)
        trackingGeneration += 1
        let generation = trackingGeneration

        let report: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.trackingGeneration == generation,
                      self.isTracking, done > self.progress.done else { return }
                self.progress = (done, total)
            }
        }
        // The work runs detached, off the main actor. A detached task does not
        // inherit cancellation, so Cancel cancels it directly as well.
        let work = Task.detached(priority: .userInitiated) {
                    let extraction = try await MediaPipePoseExtractor().extract(from: video.url, progress: report)
                    let named = PoseExtractionResult(
                        videoName: video.displayName,
                        fps: extraction.fps,
                        width: extraction.width,
                        height: extraction.height,
                        durationS: extraction.durationS,
                        frames: extraction.frames
                    )
                    let base = try StrokeAnalysisEngine().analyze(frames: named.frames, fps: named.fps)
                    return Analysis(extraction: named, base: base)
        }
        workTask = work
        trackingTask = Task { [weak self] in
            let outcome: Result<Analysis, Error>
            do {
                outcome = .success(try await work.value)
            } catch {
                outcome = .failure(error)
            }
            self?.finishTracking(outcome, for: video, generation: generation)
        }
    }

    func cancelTracking() {
        workTask?.cancel()
        trackingTask?.cancel()
        workTask = nil
        trackingTask = nil
        trackingGeneration += 1
        if isTracking {
            isTracking = false
            holdAwake(false)
        }
    }

    private func finishTracking(_ outcome: Result<Analysis, Error>, for tracked: PickedVideo, generation: Int) {
        guard generation == trackingGeneration, video == tracked else { return }
        workTask = nil
        trackingTask = nil
        isTracking = false
        holdAwake(false)
        switch outcome {
        case .success(let found):
            adopt(found, videoAt: tracked)
        case .failure(let error) where error is CancellationError:
            break
        case .failure(let error):
            trackingError = "\(error.localizedDescription) Try running it again, or choose another video."
        }
    }

    /// Leaves a failed tracking run: back to Home with nothing shown.
    func dismissTrackingError() {
        trackingError = nil
    }

    /// Shows a finished analysis with no corrections: after tracking, and (with
    /// no video, in tests) straight from saved landmarks. A clip reopened from
    /// the library will come in this way too.
    func show(_ found: Analysis, videoURL: URL?) {
        analysis = found
        estimatedMS = found.base.strokes.events
            .filter { $0.contribution == 2 }
            .flatMap { event in event.strokeTimesMS.filter { $0 != event.tMS } }
        resetEdits()
        applyEdits()
        exportURL = try? LandmarkJSONExporter.write(result: found.extraction)
        if let videoURL {
            playback.load(url: videoURL, durationS: found.extraction.durationS)
        }
    }

    /// Tracking needs the app in front. The screen stays awake for it, and a
    /// short trip to another app is covered by background time.
    private func holdAwake(_ hold: Bool) {
        let application = UIApplication.shared
        application.isIdleTimerDisabled = hold
        if hold {
            backgroundTask = application.beginBackgroundTask(withName: "Pose tracking") { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
        } else {
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: - Library

    /// Shows a freshly tracked clip and saves it: a new clip moves its video
    /// into the library; Track again on a saved clip replaces its landmarks.
    /// If saving fails the result is still shown, with the reason.
    func adopt(_ found: Analysis, videoAt tracked: PickedVideo) {
        var videoURL = tracked.url
        if let store {
            do {
                if let clipID {
                    try store.replaceLandmarks(of: clipID, with: found.extraction)
                } else {
                    let meta = try store.create(videoAt: tracked.url, name: tracked.displayName, extraction: found.extraction)
                    clipID = meta.id
                    clipName = meta.name
                    videoURL = store.videoURL(for: meta)
                    video = PickedVideo(url: videoURL, displayName: meta.name)
                }
                saveError = nil
            } catch {
                saveError = "Couldn't save this clip. \(error.localizedDescription)"
            }
        }
        recountNotice = nil
        show(found, videoURL: videoURL)
        persist()
    }

    /// Reopens a saved clip without tracking: the engine runs again on the
    /// saved landmarks, and the saved corrections are applied on top.
    func open(_ id: UUID) {
        guard let store, !isTracking else { return }
        // Already on screen: nothing to load.
        if clipID == id, analysis != nil { return }
        do {
            let loaded = try store.load(id)
            let base = try StrokeAnalysisEngine().analyze(frames: loaded.extraction.frames, fps: loaded.extraction.fps)
            resetForNewVideo()
            video?.deleteCopy()
            video = PickedVideo(url: loaded.videoURL, displayName: loaded.meta.name)
            canAnalyze = true
            clipID = id
            clipName = loaded.meta.name
            show(Analysis(extraction: loaded.extraction, base: base), videoURL: loaded.videoURL)
            history = loaded.history
            nextCorrectionID = (loaded.history.map(\.id).max() ?? -1) + 1
            applyEdits()
            let count = strokes?.strokeCount ?? 0
            if count != loaded.meta.savedCount {
                recountNotice = loaded.meta.engineVersion == ClipStore.engineVersion
                    ? "Recounted: \(loaded.meta.savedCount) when saved, \(count) now."
                    : "Recounted with a newer version: \(loaded.meta.savedCount) when saved, \(count) now."
            }
            // Corrections are tied to stroke times, which a new engine can move.
            if !history.isEmpty, loaded.meta.engineVersion != ClipStore.engineVersion {
                recountNotice = [recountNotice ?? "Recounted with a newer version.", "Your earlier corrections may no longer line up, so check them."]
                    .joined(separator: " ")
            }
            if loaded.historyWasUnreadable {
                recountNotice = [recountNotice, "Your earlier corrections couldn't be read, so they aren't applied. The file was kept."]
                    .compactMap { $0 }
                    .joined(separator: " ")
            }
            // A new engine can move strokes, and so the rate and the checks
            // the list shows, without changing the count.
            if count != loaded.meta.savedCount || loaded.meta.engineVersion != ClipStore.engineVersion {
                persist()
            }
        } catch {
            errorMessage = "Couldn't open “\(store.clips.first { $0.id == id }?.name ?? "that clip")”. \(error.localizedDescription)"
        }
    }

    func rename(to name: String) {
        guard let store, let clipID else { return }
        do {
            try store.rename(clipID, to: name)
            clipName = store.clips.first { $0.id == clipID }?.name ?? clipName
        } catch {
            saveError = "Couldn't rename this clip. \(error.localizedDescription)"
        }
    }

    /// Deletes a saved clip; if it is the one open, the screen closes first.
    func deleteClip(_ id: UUID) throws {
        guard let store else { return }
        if clipID == id { closeClip() }
        try store.delete(id)
    }

    /// Leaves the clip on screen, back to Home.
    func closeClip() {
        cancelTracking()
        if reviewing { closeReview() }
        resetForNewVideo()
        video?.deleteCopy()
        video = nil
    }

    /// Saves the corrections and the figures the library list shows.
    private func persist() {
        guard let store, let clipID, let strokes else { return }
        do {
            try store.saveEdits(
                of: clipID,
                history: history,
                count: strokes.strokeCount,
                averageRateSpm: strokes.rateSpm,
                review: reviewStatus
            )
        } catch {
            saveError = "Couldn't save your corrections. \(error.localizedDescription)"
        }
    }

    // MARK: - Corrections

    private func resetEdits() {
        history = []
        if reviewing { closeReview() }
        reviewIndex = 0
    }

    /// Re-derives everything shown from the base analysis plus the history.
    private func applyEdits() {
        guard let analysis else { return }
        let totals = Correction.totals(of: history)
        addedMS = totals.addedMS
        removedMS = totals.removedMS
        dismissed = totals.dismissed
        let current = StrokeEdits.apply(to: analysis.base.strokes, addedMS: addedMS, removedMS: removedMS)
        let times = Set(current.strokeTimesMS)
        keptMS = totals.keptMS.filter { times.contains($0) }
        strokes = current
        rate = StrokeRateSeries(strokes: current)
        flags = StrokeFlags.find(base: analysis.base, current: current).filter { !dismissed.contains($0.id) }
        reviewIndex = min(reviewIndex, max(0, flags.count - 1))
    }

    private func removal(of times: [Double]) -> Correction.Action {
        .remove(Correction.removal(of: times, base: analysis?.base.strokes.strokeTimesMS ?? [], addedMS: addedMS))
    }

    private func record(_ action: Correction.Action, atMS: Double, fromReview: Bool) {
        history.append(Correction(id: nextCorrectionID, action: action, atMS: atMS, fromReview: fromReview))
        nextCorrectionID += 1
        applyEdits()
        persist()
    }

    /// Takes one correction back, whatever came after it.
    func undo(_ correction: Correction) {
        history.removeAll { $0.id == correction.id }
        applyEdits()
        persist()
        if reviewing { loopCurrentFlag() }
    }

    func undoAllEdits() {
        history = []
        reviewIndex = 0
        applyEdits()
        persist()
    }

    /// The counted stroke nearest the playhead, if one is close enough to mean it.
    func strokeNearPlayhead(timeS: Double) -> Double? {
        guard let strokes else { return nil }
        let nowMS = timeS * 1000
        let reachMS = max(300, 500 * (strokes.strokeIntervalS ?? 0))
        var best: Double?
        for time in strokes.strokeTimesMS where abs(time - nowMS) <= reachMS {
            if best == nil || abs(time - nowMS) < abs(best! - nowMS) { best = time }
        }
        return best
    }

    func addStroke(atMS time: Double) {
        guard let strokes else { return }
        // Whole milliseconds, rounded down so a stroke added at the playhead
        // is already counted there.
        let time = time.rounded(.down)
        guard !StrokeEdits.hasStroke(near: time, in: strokes.strokeTimesMS) else { return }
        record(.add([time]), atMS: time, fromReview: false)
    }

    func removeStroke(atMS time: Double) {
        guard let strokes, strokes.strokeTimesMS.contains(time) else { return }
        record(removal(of: [time]), atMS: time, fromReview: false)
    }

    func addStrokeAtPlayhead() {
        addStroke(atMS: playback.timeS * 1000)
    }

    func removeStrokeAtPlayhead() {
        guard let time = strokeNearPlayhead(timeS: playback.timeS) else { return }
        removeStroke(atMS: time)
    }

    // MARK: - Review

    /// Opens review on the first doubtful spot: the video goes to it and
    /// loops it at quarter speed with the arms drawn, so the answer is one
    /// look and one tap.
    func openReview() {
        guard analysis != nil else { return }
        if beforeReview == nil {
            beforeReview = (playback.speed, overlayMode)
        }
        reviewing = true
        reviewIndex = 0
        if !flags.isEmpty {
            playback.setSpeed(0.25)
            if overlayMode == .off { overlayMode = .arms }
        }
        loopCurrentFlag()
    }

    func closeReview() {
        reviewing = false
        playback.stopLoop()
        playback.pause()
        if let beforeReview {
            playback.setSpeed(beforeReview.speed)
            overlayMode = beforeReview.overlay
        }
        beforeReview = nil
    }

    /// The flag on screen in review; nil once every flag is answered.
    var currentFlag: StrokeFlag? {
        reviewing && flags.indices.contains(reviewIndex) ? flags[reviewIndex] : nil
    }

    /// The stretch of video a flag is about, with half a second either side.
    static func segment(of flag: StrokeFlag) -> (startS: Double, endS: Double) {
        switch flag.kind {
        case .gap:
            return (((flag.startMS ?? flag.tMS) - 500) / 1000, ((flag.endMS ?? flag.tMS) + 500) / 1000)
        case .short, .weak:
            return ((flag.tMS - 700) / 1000, (flag.tMS + 500) / 1000)
        }
    }

    func loopCurrentFlag() {
        guard let flag = currentFlag else {
            playback.stopLoop()
            playback.pause()
            return
        }
        let segment = Self.segment(of: flag)
        playback.loop(from: segment.startS, to: segment.endS)
    }

    /// Answers the flag on screen. `yes` means the count was right as the
    /// engine read it at a doubtful stroke (it is a stroke, there are two),
    /// or, for a gap, that strokes were missed. The correction applies at
    /// once and the next flag starts looping.
    func answerFlag(yes: Bool) {
        guard let flag = currentFlag else { return }
        switch (flag.kind, yes) {
        case (.gap, true):
            record(.add(flag.suggestedMS), atMS: flag.tMS, fromReview: true)
        case (.gap, false):
            record(.keep(flagID: flag.id, timesMS: []), atMS: flag.tMS, fromReview: true)
        case (_, false):
            record(removal(of: flag.removeMS), atMS: flag.tMS, fromReview: true)
        case (_, true):
            record(.keep(flagID: flag.id, timesMS: flag.removeMS), atMS: flag.tMS, fromReview: true)
        }
        loopCurrentFlag()
    }

    func showFlag(at index: Int) {
        guard reviewing, !flags.isEmpty else { return }
        reviewIndex = (index % flags.count + flags.count) % flags.count
        loopCurrentFlag()
    }

    func skipFlag() {
        showFlag(at: reviewIndex + 1)
    }
}
