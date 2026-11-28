import AnalysisEngine
import SwiftUI

/// The result: the video pinned at the top, everything else scrolling under
/// it, and the clip's actions in the navigation bar.
struct ResultView: View {
    @Environment(SwimSession.self) private var session
    @State private var isShowingGuide = false

    /// The video never takes more than this share of the screen's height.
    private static let maxVideoShare: CGFloat = 0.45

    var body: some View {
        GeometryReader { geometry in
            if let analysis = session.analysis, let strokes = session.strokes {
                VStack(spacing: 0) {
                    VideoStage(analysis: analysis, maxHeight: geometry.size.height * Self.maxVideoShare)
                    ScrollView {
                        details(analysis: analysis, strokes: strokes, width: geometry.size.width)
                            .padding(.horizontal, 16)
                            .padding(.top, 16)
                            .padding(.bottom, 48)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .background(Color.bg.ignoresSafeArea())
        .navigationTitle(session.fileName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                overlayMenu
                moreMenu
            }
        }
        .sheet(isPresented: $isShowingGuide) {
            FilmingGuide {}
        }
    }

    @ViewBuilder
    private func details(analysis: SwimSession.Analysis, strokes: StrokeSet, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if strokes.strokeCount == 0 {
                NoStrokesPanel(showGuide: { isShowingGuide = true })
            } else {
                StatsReadout(strokes: strokes, playback: session.playback, style: width < 500 ? .twoColumns : .fourColumns)
                ReviewBar(strokes: strokes)

                let note = Copy.swimNote(strokes: strokes, base: analysis.base)
                Text(note.text)
                    .font(.footnote)
                    .foregroundStyle(note.warn ? Color.warn : Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if let rate = session.rate, rate.points.count >= 2 {
                    RateSection(analysis: analysis, strokes: strokes, rate: rate)
                }
            }
            TrackingSection(analysis: analysis, strokes: strokes)
        }
    }

    // MARK: - Toolbar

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
                .symbolVariant(session.overlayMode == .off ? .none : .fill)
        }
        .accessibilityLabel("Pose overlay")
        .accessibilityValue(session.overlayMode.label)
    }

    private var moreMenu: some View {
        Menu {
            if session.hasEdits {
                Button(role: .destructive) {
                    session.undoAllEdits()
                } label: {
                    Label("Undo all corrections", systemImage: "arrow.uturn.backward")
                }
            }
            Button {
                session.analyze()
            } label: {
                Label("Track again", systemImage: "arrow.clockwise")
            }
            if let exportURL = session.exportURL {
                ShareLink(item: exportURL) {
                    Label("Export landmarks", systemImage: "square.and.arrow.up")
                }
            }
            Divider()
            Button {
                isShowingGuide = true
            } label: {
                Label("How to film a clip", systemImage: "questionmark.circle")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More")
    }
}

/// Tracking finished but found no strokes: no swimmer, too small, or no
/// rhythm. The video stays above so the swimmer can see why.
private struct NoStrokesPanel: View {
    let showGuide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No strokes found")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.text)
            Text("The swimmer may be too small in frame, filmed from the front or behind, or not tracked at all. A steady side view from deck level counts best.")
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button("How to film a clip", action: showGuide)
                .buttonStyle(.bordered)
        }
    }
}
