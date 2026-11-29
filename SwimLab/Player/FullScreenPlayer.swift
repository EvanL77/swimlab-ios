import AnalysisEngine
import SwiftUI

/// The clip filling the screen: what the result screen becomes with the
/// phone sideways, and what the full-screen button opens in portrait. As in
/// Photos, a tap shows or hides the controls, and they fade on their own 3 s
/// after the last touch while the video plays. An optional HUD in the corner
/// keeps the live rate and count in view; whether it shows is remembered.
struct FullScreenPlayer: View {
    @Environment(SwimSession.self) private var session
    let analysis: SwimSession.Analysis
    let strokes: StrokeSet
    /// Leaves full screen, when it was opened from portrait; shown as the
    /// last button of the control row.
    var close: (() -> Void)?

    @AppStorage("showsHUD") private var showsHUD = true
    @State private var showsControls = true
    /// Bumped on every touch, restarting the 3 s before the controls fade.
    @State private var lastTouch = 0

    private var aspect: CGFloat {
        CGFloat(analysis.extraction.width) / CGFloat(max(analysis.extraction.height, 1))
    }

    var body: some View {
        let playback = session.playback
        ZStack {
            Color.black.ignoresSafeArea()

            ZStack {
                PlayerLayerView(player: playback.player)
                    .accessibilityHidden(true)
                PoseOverlay(extraction: analysis.extraction, mode: session.overlayMode, playback: playback)
            }
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { toggleControls() }
            .modifier(FrameJog(playback: playback))
            .accessibilityElement()
            .accessibilityLabel("Video")
            .accessibilityAction(named: "Play or pause") { playback.togglePlay() }

            if showsHUD, strokes.strokeCount > 0 {
                LiveHUD(strokes: strokes, playback: playback)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(16)
                    .allowsHitTesting(false)
            }

            if showsControls {
                chrome
                    .transition(.opacity)
            }
        }
        .statusBarHidden(!showsControls)
        .persistentSystemOverlays(showsControls ? .automatic : .hidden)
        .toolbar(.hidden, for: .navigationBar)
        .animation(.easeOut(duration: 0.25), value: showsControls)
        .animation(.easeOut(duration: 0.2), value: showsHUD)
        // The controls fade 3 s after the last touch while the video plays.
        .task(id: FadeKey(touch: lastTouch, playing: playback.isPlaying, shown: showsControls)) {
            guard showsControls, playback.isPlaying else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showsControls = false }
        }
    }

    private struct FadeKey: Equatable {
        let touch: Int
        let playing: Bool
        let shown: Bool
    }

    private func toggleControls() {
        showsControls.toggle()
        lastTouch += 1
    }

    /// Any touch on the controls keeps them up for another 3 s.
    private func touched() {
        lastTouch += 1
    }

    private var chrome: some View {
        VStack(spacing: 0) {
            // The HUD has the top-left corner; leaving full screen is the
            // button at the end of the control row.
            HStack(spacing: 8) {
                Spacer()
                roundButton(showsHUD ? "gauge.with.dots.needle.67percent" : "gauge.with.dots.needle.0percent", label: showsHUD ? "Hide live figures" : "Show live figures") {
                    showsHUD.toggle()
                    touched()
                }
                .accessibilityValue(showsHUD ? "Shown" : "Hidden")
                overlayMenu
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Spacer()

            PlayerControls(strokes: strokes, onVideo: true, fullScreen: close, isFullScreen: true)
                .padding(.top, 4)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .simultaneousGesture(TapGesture().onEnded { touched() })
                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in touched() })
        }
        .environment(\.colorScheme, .dark)
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.text)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var overlayMenu: some View {
        @Bindable var session = session
        return Menu {
            Picker("Overlay", selection: $session.overlayMode) {
                ForEach(OverlayMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
        } label: {
            Image(systemName: session.overlayMode == .off ? "figure.stand" : "figure.arms.open")
                .font(.body.weight(.semibold))
                .foregroundStyle(session.overlayMode == .off ? Color.text : Color.accent)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel("Pose overlay")
        .accessibilityValue(session.overlayMode.label)
        .simultaneousGesture(TapGesture().onEnded { touched() })
    }
}

/// The live rate and count in a small translucent pill over the video, like
/// a broadcast score bug: two figures, units only.
struct LiveHUD: View {
    let strokes: StrokeSet
    let playback: PlaybackController

    var body: some View {
        TimelineView(.animation) { _ in
            let figures = LiveFigures.at(timeMS: playback.timeS * 1000, strokes: strokes)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(figures.rateSpm.map { Format.fixed($0, 0) } ?? "—")
                        .font(.figure(.title2))
                        .foregroundStyle(Color.text)
                    Text("/min")
                        .font(.figure(.caption))
                        .foregroundStyle(Color.secondaryText)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(figures.strokeCount)")
                        .font(.figure(.title2))
                        .foregroundStyle(Color.accent)
                    Text("/\(figures.totalStrokes)")
                        .font(.figure(.caption))
                        .foregroundStyle(Color.secondaryText)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(figures.spokenSummary(review: .none))
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
