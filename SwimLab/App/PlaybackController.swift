import AVFoundation
import Observation

/// The player behind the playback screen: what `<video>` is to the web page.
/// Views read `timeS` every frame from inside a `TimelineView`, so the time
/// itself is deliberately not observed; only play state is.
@MainActor
@Observable
final class PlaybackController {
    private(set) var isPlaying = false
    private(set) var durationS = 0.0

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    /// A Replay in progress pauses the video here.
    @ObservationIgnored private var replayStopS: Double?
    /// While a seek is in flight the player still reports the old time; the
    /// target is what the screen should show.
    @ObservationIgnored private var seekTargetS: Double?
    @ObservationIgnored private var isSeeking = false

    init() {
        // The web video is muted, and a swim clip's sound adds nothing.
        player.isMuted = true
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 60),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let stop = self.replayStopS, time.seconds >= stop else { return }
                self.replayStopS = nil
                self.pause()
            }
        }
    }

    /// Current playback position in seconds.
    var timeS: Double {
        if let seekTargetS { return seekTargetS }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? min(max(seconds, 0), durationS) : 0
    }

    func load(url: URL, durationS: Double) {
        pause()
        replayStopS = nil
        seekTargetS = nil
        self.durationS = durationS
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
        seek(to: 0)
    }

    func unload() {
        pause()
        player.replaceCurrentItem(with: nil)
        durationS = 0
    }

    func play() {
        // Like a web video, playing from the end starts over.
        if timeS >= durationS - 0.01 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlay() {
        replayStopS = nil
        isPlaying ? pause() : play()
    }

    /// Exact seek. Requests made while one is in flight collapse to the
    /// latest, which keeps scrubbing immediate.
    func seek(to seconds: Double) {
        seekTargetS = min(max(seconds, 0), durationS)
        guard !isSeeking else { return }
        chaseSeek()
    }

    private func chaseSeek() {
        guard let target = seekTargetS else { return }
        isSeeking = true
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                if self.seekTargetS == target {
                    self.seekTargetS = nil
                } else {
                    self.chaseSeek()
                }
            }
        }
    }

    /// Pauses and moves by an offset: a frame step or a keyboard nudge.
    func step(by seconds: Double) {
        replayStopS = nil
        pause()
        seek(to: timeS + seconds)
    }

    /// Pauses and jumps, for scrubbing and for showing a flagged spot.
    func scrub(to seconds: Double) {
        replayStopS = nil
        pause()
        seek(to: seconds)
    }

    /// Plays a stretch and stops at its end.
    func replay(from startS: Double, to stopS: Double) {
        seek(to: max(0, startS))
        replayStopS = min(durationS, stopS)
        player.play()
        isPlaying = true
    }
}
