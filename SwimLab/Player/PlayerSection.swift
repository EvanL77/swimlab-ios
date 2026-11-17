import AnalysisEngine
import SwiftUI

/// The video with its overlay and readouts, the time bar and the review bar.
/// The layout follows the web player's container rules: on a wide player the
/// swim figures sit on the video like a broadcast readout; on a narrow one
/// they become a strip under it, in four columns or two.
struct PlayerSection: View {
    @Environment(SwimSession.self) private var session
    let analysis: SwimSession.Analysis
    let strokes: StrokeSet
    let viewportHeight: CGFloat

    @State private var availableWidth: CGFloat = 0

    private var aspect: CGFloat {
        CGFloat(analysis.extraction.width) / CGFloat(max(analysis.extraction.height, 1))
    }

    /// As wide as the clip allows while the video still fits the screen.
    private var playerWidth: CGFloat {
        let maxVideoHeight = max(240, viewportHeight - 156)
        return min(availableWidth, maxVideoHeight * aspect)
    }

    var body: some View {
        let width = playerWidth
        let statsOnVideo = width > 560
        VStack(spacing: 12) {
            if width > 0 {
                videoBox(statsOnVideo: statsOnVideo)
                    .frame(width: width, height: width / aspect)

                if !statsOnVideo {
                    StatsReadout(strokes: strokes, playback: session.playback, style: width <= 400 ? .twoColumns : .fourColumns)
                }

                ReviewBar(strokes: strokes)

                let note = Copy.swimNote(strokes: strokes, base: analysis.base)
                Text(note.text)
                    .font(.footnote)
                    .foregroundStyle(note.warn ? Color.warn : Color.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: width > 0 ? width : nil)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { availableWidth = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video with swimming overlay")
    }

    private func videoBox(statsOnVideo: Bool) -> some View {
        @Bindable var session = session
        let playback = session.playback
        return ZStack {
            PlayerLayerView(player: playback.player)
                .onTapGesture { playback.togglePlay() }
                .accessibilityHidden(true)

            PoseOverlay(extraction: analysis.extraction, mode: session.overlayMode, playback: playback)
        }
        .overlay(alignment: .topLeading) {
            TimelineView(.animation) { _ in
                Text(Format.clock(playback.timeS))
                    .font(.figure(.title2))
                    .foregroundStyle(Color.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color.hud, in: RoundedRectangle(cornerRadius: Radius.inset))
            }
            .padding(12)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay(alignment: .topTrailing) {
            if statsOnVideo {
                StatsReadout(strokes: strokes, playback: playback, style: .onVideo)
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomLeading) {
            Button {
                playback.togglePlay()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.body)
                    .foregroundStyle(Color.text)
                    .frame(width: 44, height: 44)
                    .background(Color.hud, in: Circle())
            }
            .padding(12)
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                Text("Overlay")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityHidden(true)
                // A menu with its own label, so the value matches the
                // footnote size of "Overlay" the way the web select does.
                Menu {
                    Picker("Overlay", selection: $session.overlayMode) {
                        ForEach(OverlayMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(session.overlayMode.label)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.text)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 36)
                    .background(Color.control, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Overlay")
                .accessibilityValue(session.overlayMode.label)
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
            .background(Color.hud, in: RoundedRectangle(cornerRadius: Radius.inset))
            .padding(12)
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: Radius.panel))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Color.line, lineWidth: 1)
        }
    }
}

/// The stats beside the video follow playback: the count and swim time run
/// with the clock, rate and time per stroke come from the latest few strokes,
/// and all of them settle on the whole-swim figures once the swim is over.
struct StatsReadout: View {
    enum Style { case onVideo, fourColumns, twoColumns }

    let strokes: StrokeSet
    let playback: PlaybackController
    let style: Style

    var body: some View {
        TimelineView(.animation) { _ in
            let live = LiveMetrics.at(timeMS: playback.timeS * 1000, strokes: strokes)
            let rate = live.rateSpm.flatMap { $0 != 0 ? Format.fixed($0, 0) : nil }
            let interval = live.strokeIntervalS.flatMap { $0 != 0 ? Format.fixed($0, 2) : nil }
            let swimTime = Format.clock(live.swimTimeS, rounded: live.final)
            content(live: live, rate: rate, interval: interval, swimTime: swimTime)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Swim metrics")
        .accessibilityValue(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        let live = LiveMetrics.at(timeMS: playback.timeS * 1000, strokes: strokes)
        var parts = ["\(live.strokeCount) of \(strokes.strokeCount) strokes"]
        if let rate = live.rateSpm { parts.append("\(Format.fixed(rate, 0)) strokes per minute") }
        if let interval = live.strokeIntervalS { parts.append("\(Format.fixed(interval, 2)) seconds per stroke") }
        parts.append("swim time \(Format.clock(live.swimTimeS, rounded: live.final))")
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func content(live: LiveMetrics, rate: String?, interval: String?, swimTime: String) -> some View {
        switch style {
        case .onVideo:
            Grid(alignment: .trailingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 4) {
                GridRow {
                    label("Strokes").gridColumnAlignment(.leading)
                    count(live)
                }
                GridRow {
                    label("Stroke rate")
                    figure(rate, unit: "/min")
                }
                GridRow {
                    label("Per stroke")
                    figure(interval, unit: "s")
                }
                GridRow {
                    label("Swim time")
                    figure(swimTime, unit: nil)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.hud, in: RoundedRectangle(cornerRadius: Radius.inset))
        case .fourColumns, .twoColumns:
            let columns = Array(
                repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                count: style == .twoColumns ? 2 : 4
            )
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                cell("Strokes") { count(live) }
                cell("Stroke rate") { figure(rate, unit: "/min") }
                cell("Per stroke") { figure(interval, unit: "s") }
                cell("Swim time") { figure(swimTime, unit: nil) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Radius.panel))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Color.line, lineWidth: 1)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(style == .onVideo ? .footnote : .caption)
            .foregroundStyle(Color.secondaryText)
            .lineLimit(1)
    }

    private func cell(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            label(title)
            value()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The live stroke count is the one aqua number.
    private func count(_ live: LiveMetrics) -> some View {
        (Text("\(live.strokeCount)").foregroundStyle(Color.accent)
            + Text(" / \(strokes.strokeCount)").foregroundStyle(Color.muted))
            .font(.figure(.title3))
            .lineLimit(1)
    }

    private func figure(_ value: String?, unit: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value ?? "—")
                .font(.figure(.title3))
                .foregroundStyle(Color.text)
            if let unit, value != nil {
                Text(unit)
                    .font(.footnote)
                    .foregroundStyle(Color.muted)
            }
        }
        .lineLimit(1)
    }
}
