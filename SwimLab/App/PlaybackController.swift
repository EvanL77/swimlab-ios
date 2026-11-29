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
    /// Playback speed. Slow motion is how technique is watched.
    private(set) var speed = 1.0
    static let speeds = [1.0, 0.5, 0.25]

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    /// A stretch playing over and over, for review.
    @ObservationIgnored private var loopRange: ClosedRange<Double>?
    /// Whether review's loop is running; any touch on the player stops it.
    private(set) var isLooping = false
    /// While a seek is in flight the player still reports the old time; the
    /// target is what the screen should show.
    @ObservationIgnored private var seekTargetS: Double?
    @ObservationIgnored private var isSeeking = false
    /// The latest load; an older one that finishes late is dropped.
    @ObservationIgnored private var loadToken = UUID()

    init() {
        // The web video is muted, and a swim clip's sound adds nothing.
        player.isMuted = true
        player.actionAtItemEnd = .pause
        player.defaultRate = 1
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 60),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let loop = self.loopRange, self.isPlaying, time.seconds >= loop.upperBound {
                    self.seek(to: loop.lowerBound)
                }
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
        stopLoop()
        pause()
        seekTargetS = nil
        self.durationS = durationS
        let item = AVPlayerItem(url: url)
        let token = UUID()
        loadToken = token
        Task { @MainActor in
            // The conversion has to be on the item before the player takes it.
            item.videoComposition = await Self.standardRangeComposition(for: item.asset)
            guard token == self.loadToken else { return }
            self.player.replaceCurrentItem(with: item)
            if let endObserver = self.endObserver { NotificationCenter.default.removeObserver(endObserver) }
            self.endObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification,
                object: item,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.isPlaying = false }
            }
            self.seek(to: 0)
        }
    }

    /// iPhone clips are usually HDR (HLG). Drawn as they are, they look
    /// blown out on a screen that is not showing HDR, the Simulator included.
    /// The web app's browser converts them to standard range before showing
    /// them, and the tracker here is fed a standard-range picture too
    /// (`BrowserFrameConverter`), so the preview does the same. Standard-range
    /// clips are left alone.
    private static func standardRangeComposition(for asset: AVAsset) async -> AVVideoComposition? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let description = try? await track.load(.formatDescriptions).first else { return nil }
        let extensions = CMFormatDescriptionGetExtensions(description) as? [String: Any] ?? [:]
        let transfer = extensions[kCVImageBufferTransferFunctionKey as String] as? String
        let isHDR = transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
            || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
        // Core Image's colour management tone-maps the HDR frames into the
        // standard-range output space set below. The plain property-based
        // composition does not render in the Simulator.
        guard isHDR,
              let composition = try? await AVMutableVideoComposition.videoComposition(
                  with: asset,
                  applyingCIFiltersWithHandler: { request in
                      request.finish(with: request.sourceImage, context: nil)
                  }
              )
        else { return nil }
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return composition
    }

    func unload() {
        loadToken = UUID()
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

    /// 1x, then 0.5x, then 0.25x, then back to 1x. Takes effect at once if
    /// the video is playing.
    func cycleSpeed() {
        let index = Self.speeds.firstIndex(of: speed) ?? 0
        setSpeed(Self.speeds[(index + 1) % Self.speeds.count])
    }

    func setSpeed(_ newSpeed: Double) {
        speed = newSpeed
        // `play()` starts at the default rate; a playing video changes now.
        player.defaultRate = Float(newSpeed)
        if isPlaying { player.rate = Float(newSpeed) }
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlay() {
        stopLoop()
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
        stopLoop()
        pause()
        seek(to: timeS + seconds)
    }

    /// Pauses and jumps, for scrubbing and for showing a flagged spot.
    func scrub(to seconds: Double) {
        stopLoop()
        pause()
        seek(to: seconds)
    }

    /// Plays a stretch over and over at the current speed until something
    /// else moves the video. The end stays short of the clip's end, where the
    /// player would stop.
    func loop(from startS: Double, to endS: Double) {
        let start = min(max(0, startS), max(0, durationS - 0.1))
        let end = min(max(start + 0.2, endS), max(start, durationS - 0.05))
        loopRange = start...end
        isLooping = true
        seek(to: start)
        player.play()
        isPlaying = true
    }

    func stopLoop() {
        loopRange = nil
        if isLooping { isLooping = false }
    }
}
