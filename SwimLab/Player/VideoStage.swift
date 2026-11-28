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
                .onTapGesture { playback.togglePlay() }
                .accessibilityHidden(true)

            PoseOverlay(extraction: analysis.extraction, mode: session.overlayMode, playback: playback)
        }
        .overlay(alignment: .topLeading) {
            TimelineView(.animation) { _ in
                Text(Format.clock(playback.timeS))
                    .font(.figure(.headline))
                    .foregroundStyle(Color.text)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.hud, in: RoundedRectangle(cornerRadius: Radius.inset))
            }
            .padding(8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
            .padding(8)
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
        }
    }
}

/// The stats beside the video follow playback: the count and swim time run
/// with the clock, rate and time per stroke come from the latest few strokes,
/// and all of them settle on the whole-swim figures once the swim is over.
struct StatsReadout: View {
    enum Style { case fourColumns, twoColumns }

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
            .font(.caption)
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
