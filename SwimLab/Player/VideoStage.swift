import AnalysisEngine
import SwiftUI

/// The clip, edge to edge and pinned above everything else on the result
/// screen. As wide as the screen allows while staying within `maxHeight`, so
/// a tall clip cannot push the figures below off the screen.
struct VideoStage: View {
    @Environment(SwimSession.self) private var session
    let analysis: SwimSession.Analysis
    let maxHeight: CGFloat

    @State private var availableWidth: CGFloat = 0

    private var aspect: CGFloat {
        CGFloat(analysis.extraction.width) / CGFloat(max(analysis.extraction.height, 1))
    }

    var body: some View {
        let width = max(0, min(availableWidth, maxHeight * aspect))
        ZStack {
            if width > 0 {
                videoBox.frame(width: width, height: width / aspect)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: width > 0 ? width / aspect : maxHeight)
        .background(Color.black)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { availableWidth = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video with swimming overlay")
    }

    private var videoBox: some View {
        let playback = session.playback
        return ZStack {
            PlayerLayerView(player: playback.player)
                .accessibilityHidden(true)

            PoseOverlay(extraction: analysis.extraction, mode: session.overlayMode, playback: playback)
        }
        .contentShape(Rectangle())
        // Tap plays and pauses; a sideways swipe jogs frame by frame, like a
        // scrub wheel. Nothing is drawn over the swimmer.
        .onTapGesture { playback.togglePlay() }
        .modifier(FrameJog(playback: playback))
        .accessibilityAction(named: "Play or pause") { playback.togglePlay() }
    }
}

/// A sideways swipe on the video steps through it frame by frame, like a
/// scrub wheel: one tracked frame per 8 points.
struct FrameJog: ViewModifier {
    let playback: PlaybackController

    /// Where the swipe started, in clip seconds.
    @State private var startS: Double?

    private static let pointsPerFrame: CGFloat = 8

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) || startS != nil else { return }
                    if startS == nil {
                        playback.pause()
                        startS = playback.timeS
                    }
                    let frames = (value.translation.width / Self.pointsPerFrame).rounded()
                    playback.scrub(to: (startS ?? 0) + Double(frames) * PlayerControls.frameStepS)
                }
                .onEnded { _ in startS = nil }
        )
    }
}
