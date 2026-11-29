import AnalysisEngine
import SwiftUI

/// The live figures, directly under the timeline: the current stroke rate and
/// the count so far in large figures, the running average, last interval and
/// swim time beneath. Every value comes from `LiveFigures` at the playhead, so
/// they follow playing, scrubbing and jumps from the chart alike.
struct LiveMetricsView: View {
    let strokes: StrokeSet
    let playback: PlaybackController
    var review: SwimSession.ReviewStatus = .none

    var body: some View {
        TimelineView(.animation) { _ in
            LiveMetricsContent(
                figures: .at(timeMS: playback.timeS * 1000, strokes: strokes),
                review: review,
                // Figures animate when a stroke lands during playback, never
                // while scrubbing or stepping.
                animates: playback.isPlaying
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.bg)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.line).frame(height: 1)
        }
    }
}

private struct LiveMetricsContent: View {
    let figures: LiveFigures
    let review: SwimSession.ReviewStatus
    let animates: Bool

    /// "Strokes · reviewed" once every doubtful spot is answered, "Strokes ·
    /// 1 unchecked" while some are open.
    private var countLabel: String {
        switch review {
        case .none: "Strokes"
        case .open(let count): "Strokes · \(count) unchecked"
        case .reviewed: "Strokes · reviewed"
        }
    }

    /// A brief aqua flash on the count as each stroke lands.
    @State private var flashing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                primary(label: "Stroke rate") {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(figures.rateSpm.map { Format.fixed($0, 0) } ?? "—")
                            .font(.figure(.largeTitle))
                            .foregroundStyle(Color.text)
                            .contentTransition(.numericText(value: figures.rateSpm ?? 0))
                        if figures.rateSpm != nil {
                            unit("/min")
                        }
                    }
                }
                Spacer(minLength: 0)
                primary(label: countLabel, trailing: true) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(figures.strokeCount)")
                            .font(.figure(.largeTitle))
                            .foregroundStyle(flashing ? Color.accent : Color.text)
                            .contentTransition(.numericText(value: Double(figures.strokeCount)))
                        unit("of \(figures.totalStrokes)")
                    }
                }
            }
            .animation(animates ? .snappy(duration: 0.25) : nil, value: figures.strokeCount)

            HStack(spacing: 0) {
                secondary("avg", figures.averageRateSpm.map { Format.fixed($0, 0) }, unit: "/min")
                dot
                secondary("last", figures.lastIntervalS.map { Format.fixed($0, 2) }, unit: "s")
                dot
                secondary("swim", Format.clock(figures.swimTimeS, rounded: figures.phase == .final), unit: nil)
                Spacer(minLength: 8)
                if figures.phase == .final {
                    Text("Final")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 8)
                        .background(Color.control, in: Capsule())
                }
            }
            .lineLimit(1)
        }
        // Large figures on one line; past this size they would wrap.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .onChange(of: figures.strokeCount) { old, new in
            guard animates, new > old else { return }
            flashing = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.easeOut(duration: 0.45)) { flashing = false }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live figures")
        .accessibilityValue(summary)
    }

    private func primary(label: String, trailing: Bool = false, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 0) {
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            value()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func unit(_ text: String) -> some View {
        Text(text)
            .font(.figure(.subheadline))
            .foregroundStyle(Color.muted)
    }

    private func secondary(_ label: String, _ value: String?, unit: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(Color.secondaryText)
            Text(value ?? "—")
                .font(.figure(.footnote))
                .foregroundStyle(Color.text)
            if let unit, value != nil {
                Text(unit)
                    .font(.footnote)
                    .foregroundStyle(Color.muted)
            }
        }
    }

    private var dot: some View {
        Text("·")
            .font(.footnote)
            .foregroundStyle(Color.muted)
            .padding(.horizontal, 6)
    }

    private var summary: String {
        var parts = ["\(figures.strokeCount) of \(figures.totalStrokes) strokes"]
        switch review {
        case .none: break
        case .open(let count): parts.append("\(count) unchecked")
        case .reviewed: parts.append("reviewed")
        }
        if let rate = figures.rateSpm { parts.append("\(Format.fixed(rate, 0)) strokes per minute") }
        if let average = figures.averageRateSpm { parts.append("average \(Format.fixed(average, 0))") }
        if let last = figures.lastIntervalS { parts.append("last stroke \(Format.fixed(last, 2)) seconds") }
        parts.append("swim time \(Format.clock(figures.swimTimeS, rounded: figures.phase == .final))")
        if figures.phase == .final { parts.append("final") }
        return parts.joined(separator: ", ")
    }
}
