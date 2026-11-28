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
    // Doubtful spots are put to the swimmer one at a time, and any stroke can
    // be added or removed at the playhead. A fresh result opens in viewing
    // mode, where nothing can change the count.

    private(set) var addedMS: [Double] = []
    private(set) var removedMS: [Double] = []
    private(set) var dismissed: Set<String> = []
    private(set) var editMode = false
    private(set) var reviewing = false
    private(set) var reviewIndex = 0
    /// Bumped on every correction, for haptics.
    private(set) var correctionCount = 0

    var overlayMode: OverlayMode = .off
    let playback = PlaybackController()

    @ObservationIgnored private var trackingTask: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<Analysis, Error>?
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    var fileName: String { video?.displayName ?? "" }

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
    var hasEdits: Bool { !addedMS.isEmpty || !removedMS.isEmpty || !dismissed.isEmpty }
    var currentFlag: StrokeFlag? { reviewing && flags.indices.contains(reviewIndex) ? flags[reviewIndex] : nil }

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
        defer { isLoadingVideo = false }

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

        let report: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.isTracking, done > self.progress.done else { return }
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
            self?.finishTracking(outcome, for: video)
        }
    }

    func cancelTracking() {
        workTask?.cancel()
        trackingTask?.cancel()
    }

    private func finishTracking(_ outcome: Result<Analysis, Error>, for tracked: PickedVideo) {
        isTracking = false
        holdAwake(false)
        guard video == tracked else { return }
        switch outcome {
        case .success(let found):
            show(found, videoURL: tracked.url)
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
        editMode = false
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

    // MARK: - Corrections

    private func resetEdits() {
        addedMS = []
        removedMS = []
        dismissed = []
        reviewing = false
        reviewIndex = 0
    }

    /// Re-derives everything shown from the base analysis plus the corrections.
    private func applyEdits(seek: Bool = false) {
        guard let analysis else { return }
        let current = StrokeEdits.apply(to: analysis.base.strokes, addedMS: addedMS, removedMS: removedMS)
        strokes = current
        rate = StrokeRateSeries(strokes: current)
        flags = StrokeFlags.find(base: analysis.base, current: current).filter { !dismissed.contains($0.id) }
        settleReview(seek: seek)
    }

    private func settleReview(seek: Bool) {
        if flags.isEmpty || !editMode { reviewing = false }
        reviewIndex = min(reviewIndex, max(0, flags.count - 1))
        if seek, let flag = currentFlag {
            playback.scrub(to: flag.tMS / 1000)
        }
    }

    private func remove(_ timesMS: [Double]) {
        for time in timesMS {
            if let index = addedMS.firstIndex(of: time) {
                addedMS.remove(at: index)
            } else {
                removedMS.append(time)
            }
        }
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

    func toggleEditMode() {
        guard analysis != nil else { return }
        editMode.toggle()
        settleReview(seek: false)
    }

    func startReview() {
        reviewing = true
        reviewIndex = 0
        settleReview(seek: true)
    }

    func answerFlag(yes: Bool) {
        guard let flag = currentFlag else { return }
        if flag.kind == .gap, yes {
            addedMS.append(contentsOf: flag.suggestedMS)
            correctionCount += 1
        } else if flag.kind != .gap, !yes {
            remove(flag.removeMS)
            correctionCount += 1
        } else {
            dismissed.insert(flag.id)
        }
        applyEdits(seek: true)
    }

    func skipFlag() {
        guard !flags.isEmpty else { return }
        reviewIndex = (reviewIndex + 1) % flags.count
        settleReview(seek: true)
    }

    func replayFlag() {
        guard let flag = currentFlag else { return }
        let fromS = (flag.kind == .gap ? flag.startMS ?? flag.tMS : flag.tMS) / 1000
        let toS = (flag.kind == .gap ? flag.endMS ?? flag.tMS : flag.tMS) / 1000
        playback.replay(from: fromS - 1, to: toS + 1)
    }

    func addStrokeAtPlayhead() {
        guard let strokes, editMode else { return }
        let time = (playback.timeS * 1000 + 0.5).rounded(.down)
        guard !strokes.strokeTimesMS.contains(time) else { return }
        addedMS.append(time)
        correctionCount += 1
        applyEdits()
    }

    func removeStrokeAtPlayhead() {
        guard editMode, let time = strokeNearPlayhead(timeS: playback.timeS) else { return }
        remove([time])
        correctionCount += 1
        applyEdits()
    }

    func undoAllEdits() {
        resetEdits()
        applyEdits()
    }
}
