import AnalysisEngine
import SwiftUI

/// The result: the video, its controls and the live figures pinned at the
/// top; the Stroke rate and Strokes tabs scrolling under them; the clip's
/// actions and the tracking dot in the navigation bar.
struct ResultView: View {
    @Environment(SwimSession.self) private var session
    @State private var isShowingGuide = false
    @State private var isShowingTracking = false
    @State private var tab = Tab.rate
    @State private var isFullScreen = false
    @State private var isRenaming = false
    @State private var newName = ""
    /// Compact height means an iPhone held sideways: the clip fills the screen.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    enum Tab: Hashable { case rate, strokes }

    /// The video never takes more than this share of the screen's height.
    private static let maxVideoShare: CGFloat = 0.45
    /// Roughly what sits between the video and the chart: controls and
    /// timeline, live figures, the tab picker and spacing.
    private static let pinnedBelowVideo: CGFloat = 266

    var body: some View {
        GeometryReader { geometry in
            if let analysis = session.analysis, let strokes = session.strokes, verticalSizeClass == .compact {
                FullScreenPlayer(analysis: analysis, strokes: strokes)
            } else if let analysis = session.analysis, let strokes = session.strokes {
                let size = geometry.size
                VStack(spacing: 0) {
                    VideoStage(analysis: analysis, maxHeight: size.height * Self.maxVideoShare)
                    PlayerControls(strokes: strokes, fullScreen: { isFullScreen = true })
                    if strokes.strokeCount > 0 {
                        LiveMetricsView(strokes: strokes, playback: session.playback, review: session.reviewStatus)
                    }
                    ScrollView {
                        details(analysis: analysis, strokes: strokes, chartHeight: chartHeight(analysis: analysis, size: size))
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                            .padding(.bottom, 48)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .sheet(isPresented: $isShowingTracking) {
                    TrackingDetailsSheet(analysis: analysis, strokes: strokes)
                }
                .sheet(isPresented: reviewBinding) {
                    ReviewSheet()
                }
                .fullScreenCover(isPresented: $isFullScreen) {
                    FullScreenPlayer(analysis: analysis, strokes: strokes) { isFullScreen = false }
                        .environment(session)
                }
            }
        }
        .background(Color.bg.ignoresSafeArea())
        .navigationTitle(session.fileName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let analysis = session.analysis {
                    qualityDot(TrackingQuality(analysis.base))
                }
                overlayMenu
                moreMenu
            }
        }
        .sheet(isPresented: $isShowingGuide) {
            FilmingGuide {}
        }
        .alert("Rename clip", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { session.rename(to: newName) }
        }
    }

    /// The chart takes what is left of the screen once the pinned part and
    /// the tab picker are placed, so on the smallest phone it is still in
    /// view without scrolling.
    private func chartHeight(analysis: SwimSession.Analysis, size: CGSize) -> CGFloat {
        let aspect = CGFloat(analysis.extraction.width) / CGFloat(max(analysis.extraction.height, 1))
        let video = min(size.width / max(aspect, 0.01), size.height * Self.maxVideoShare)
        let warning: CGFloat = TrackingQuality(analysis.base) == .good ? 0 : 44
        return min(max(size.height - video - Self.pinnedBelowVideo - warning, 96), 220)
    }

    @ViewBuilder
    private func details(analysis: SwimSession.Analysis, strokes: StrokeSet, chartHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let saveError = session.saveError {
                Label(saveError, systemImage: "exclamationmark.icloud")
                    .font(.footnote)
                    .foregroundStyle(Color.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notice = session.recountNotice {
                Label(notice, systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if strokes.strokeCount == 0 {
                NoStrokesPanel(showGuide: { isShowingGuide = true })
            } else {
                if let warning = TrackingQuality(analysis.base).warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // The way into review sits beside the tabs, so it costs the
                // chart no height.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        tabPicker
                        ReviewButton()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        tabPicker
                        ReviewButton()
                    }
                }

                switch tab {
                case .rate:
                    if let rate = session.rate, rate.points.count >= 2 {
                        RateSection(analysis: analysis, strokes: strokes, rate: rate, chartHeight: chartHeight)
                    } else {
                        Text("Too few strokes to draw a rate.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: chartHeight)
                            .background(Color.inset, in: RoundedRectangle(cornerRadius: Radius.inset))
                    }
                case .strokes:
                    StrokeList(strokes: strokes)
                }

                Text(Copy.countNote(strokes: strokes))
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Toolbar

    private var tabPicker: some View {
        Picker("Show", selection: $tab) {
            Text("Stroke rate").tag(Tab.rate)
            Text("Strokes").tag(Tab.strokes)
        }
        .pickerStyle(.segmented)
        .frame(minWidth: 200)
    }

    /// The review sheet is open exactly while the session is reviewing.
    private var reviewBinding: Binding<Bool> {
        Binding(
            get: { session.reviewing },
            set: { if !$0, session.reviewing { session.closeReview() } }
        )
    }

    private func qualityDot(_ quality: TrackingQuality) -> some View {
        Button {
            isShowingTracking = true
        } label: {
            Circle()
                .fill(quality == .good ? Color.good : quality == .uncertain ? Color.warn : Color.error)
                .frame(width: 10, height: 10)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(quality.label)
        .accessibilityHint("Shows tracking details")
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
            if session.clipID != nil {
                Button {
                    newName = session.fileName
                    isRenaming = true
                } label: {
                    Label("Rename", systemImage: "pencil")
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
