import AnalysisEngine
import SwiftUI

/// Everything that drives playback, directly under the pinned video so
/// nothing covers the swimmer: play, the clock, frame steps, speed, and the
/// stroke-marked timeline. Laid out for one thumb.
struct PlayerControls: View {
    @Environment(SwimSession.self) private var session
    let strokes: StrokeSet
    /// Drawn over the video in the full-screen player: no fill or rule of
    /// its own, as the player puts a material behind it.
    var onVideo = false
    /// Enters or leaves full screen; no button when nil.
    var fullScreen: (() -> Void)?
    var isFullScreen = false

    static let frameStepS = 1.0 / MediaPipePoseExtractor.sampleFPS

    var body: some View {
        let playback = session.playback
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Button {
                    playback.togglePlay()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")

                TimelineView(.animation) { _ in
                    Text(Format.clock(playback.timeS))
                        .font(.figure(.body))
                        .foregroundStyle(Color.text)
                }
                .accessibilityHidden(true)

                Spacer(minLength: 0)

                Button {
                    playback.step(by: -Self.frameStepS)
                } label: {
                    Image(systemName: "backward.frame.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Back one frame")

                Button {
                    playback.step(by: Self.frameStepS)
                } label: {
                    Image(systemName: "forward.frame.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Forward one frame")

                Button {
                    playback.cycleSpeed()
                } label: {
                    Text(Self.speedLabel(playback.speed))
                        .font(.figure(.subheadline))
                        .foregroundStyle(playback.speed < 1 ? Color.onAccent : Color.text)
                        // Fixed, so the buttons beside it stay put as the label changes.
                        .frame(width: 64, height: 30)
                        .background(playback.speed < 1 ? Color.accent : Color.control, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Playback speed")
                .accessibilityValue(Self.speedLabel(playback.speed))
                .accessibilityHint("Changes between normal, half and quarter speed")

                if let fullScreen {
                    Button(action: fullScreen) {
                        Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(isFullScreen ? "Exit full screen" : "Full screen")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.text)
            .padding(.horizontal, 8)
            // A one-line bar of icons and a clock: past this size it would
            // crowd and wrap, so it stops growing (VoiceOver labels still read).
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)

            TimelineBar(strokes: strokes, flags: session.flags, addedMS: session.addedMS, keptMS: session.keptMS, estimatedMS: session.estimatedMS, playback: playback)
                .padding(.horizontal, 4)
        }
        .padding(.bottom, 8)
        .background(onVideo ? Color.clear : Color.bg)
        .overlay(alignment: .bottom) {
            if !onVideo {
                Rectangle().fill(Color.line).frame(height: 1)
            }
        }
    }

    static func speedLabel(_ speed: Double) -> String {
        switch speed {
        case 0.5: "0.5×"
        case 0.25: "0.25×"
        default: "1×"
        }
    }
}
