import AnalysisEngine
import Charts
import SwiftUI

/// The Stroke rate tab: the rate through the swim with the playhead, the
/// point the playhead is on enlarged, and drag-to-seek. Underneath, muted and
/// labelled as the whole clip's, the statistics that do not move with
/// playback. A dot per stroke, the 3-stroke rate as the line (what the live
/// rate shows), and the clip average dashed.
struct RateSection: View {
    @Environment(SwimSession.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    let analysis: SwimSession.Analysis
    let strokes: StrokeSet
    let rate: StrokeRateSeries
    var chartHeight: CGFloat = 184

    /// The time under the finger while dragging on the chart.
    @State private var selectedMS: Double?
    /// Where the plot sits in the chart, for turning a tap into a time.
    @State private var plotFrame: CGRect = .zero

    private struct LinePoint: Identifiable {
        let id: Int
        let run: Int
        let tMS: Double
        let rate: Double
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChartWell(height: chartHeight) { chart }
                .accessibilityElement()
                .accessibilityLabel("Stroke rate over time")
                .accessibilityValue(chartSummary)
                .accessibilityHint("Tap or drag across the chart to move the video")

            clipStatistics
                // Compact by design; VoiceOver reads each figure in full.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

            if let note = Copy.rateNote(strokes: strokes, base: analysis.base) {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: selectedMS) { _, timeMS in
            if let timeMS { session.playback.scrub(to: timeMS / 1000) }
        }
    }

    // MARK: - Clip statistics

    private var clipStatistics: some View {
        let columns = typeSize > .xLarge ? 2 : 4
        return VStack(alignment: .leading, spacing: 8) {
            Text("Whole clip")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.secondaryText)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading), count: columns),
                alignment: .leading,
                spacing: 12
            ) {
                statistic("Average", strokes.rateSpm.flatMap { $0 != 0 ? Format.fixed($0, 0) : nil }, unit: "/min") {
                    Line()
                        .stroke(Color.secondaryText, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: 12, height: 1)
                }
                statistic("Range", rangeText, unit: nil)
                statistic("Variation", rate.variationPct.map { Format.fixed($0, 0) }, unit: "%")
                statistic("Start to finish", rate.fadePct.map(Format.signed), unit: "%")
            }
        }
    }

    private func statistic(
        _ label: String,
        _ value: String?,
        unit: String?,
        @ViewBuilder swatch: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                swatch()
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value ?? "—")
                    .font(.figure(.subheadline))
                    .foregroundStyle(Color.secondaryText)
                if let unit, value != nil {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var rangeText: String? {
        guard let low = rate.minRateSpm, let high = rate.maxRateSpm else { return nil }
        return "\(Format.fixed(low, 0))–\(Format.fixed(high, 0))"
    }

    private var chartSummary: String {
        guard let range = rangeText else { return "No rate measured" }
        return "\(rate.points.count) points, \(range) strokes per minute"
    }

    // MARK: - Chart

    /// The y axis: gridlines every 5, 10 or 20 strokes a minute, with the
    /// range padded out to whole steps.
    private var scale: (low: Double, high: Double, step: Double) {
        let values = rate.points.flatMap { [$0.rateSpm, $0.smoothedRateSpm] }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let span = high - low
        let step: Double = span > 60 ? 20 : span > 25 ? 10 : 5
        return (((low - 1) / step).rounded(.down) * step, ((high + 1) / step).rounded(.up) * step, step)
    }

    /// The smoothed line restarts after every tracking gap.
    private var linePoints: [LinePoint] {
        var run = 0
        return rate.points.enumerated().map { index, point in
            if point.afterGap { run += 1 }
            return LinePoint(id: index, run: run, tMS: point.tMS, rate: point.smoothedRateSpm)
        }
    }

    private var chart: some View {
        let durationMS = max(Double(analysis.extraction.frames.last?.tMS ?? 0), 1)
        let scale = scale
        let gridValues = Array(stride(from: scale.low, through: scale.high, by: scale.step))
        return Chart {
            RectangleMark(xStart: .value("Time", 0), xEnd: .value("Time", strokes.activeStartMS))
                .foregroundStyle(Color.shade)
            RectangleMark(xStart: .value("Time", strokes.activeEndMS), xEnd: .value("Time", durationMS))
                .foregroundStyle(Color.shade)

            ForEach(gridValues, id: \.self) { value in
                RuleMark(y: .value("Rate", value))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.white.opacity(0.08))
            }

            if let average = strokes.rateSpm, average != 0 {
                RuleMark(
                    xStart: .value("Time", strokes.activeStartMS),
                    xEnd: .value("Time", strokes.activeEndMS),
                    y: .value("Rate", average)
                )
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.secondaryText)
            }

            ForEach(Array(rate.points.enumerated()), id: \.offset) { _, point in
                PointMark(x: .value("Time", point.tMS), y: .value("Rate", point.rateSpm))
                    .symbolSize(20)
                    .foregroundStyle(Color.muted)
            }

            ForEach(linePoints) { point in
                LineMark(
                    x: .value("Time", point.tMS),
                    y: .value("Rate", point.rate),
                    series: .value("Run", point.run)
                )
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Color.accent)
            }
        }
        .chartXScale(domain: 0...durationMS)
        .chartYScale(domain: scale.low...scale.high)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXSelection(value: $selectedMS)
        .padding(.horizontal, 6)
        .padding(.vertical, 12)
        .chartOverlay { proxy in
            ZStack {
                GridLabels(proxy: proxy, values: gridValues)
                CurrentRateMark(proxy: proxy, playback: session.playback, rate: rate)
                ChartPlayhead(proxy: proxy, playback: session.playback, seeksOnTap: false)
                GeometryReader { geometry in
                    let frame = proxy.plotFrame.map { geometry[$0] } ?? .zero
                    Color.clear
                        .onAppear { plotFrame = frame }
                        .onChange(of: frame) { _, new in plotFrame = new }
                }
            }
            .allowsHitTesting(false)
        }
        // Dragging is the chart's own selection, which leaves vertical
        // scrolling alone; a tap seeks too.
        .simultaneousGesture(
            SpatialTapGesture().onEnded { tap in
                guard plotFrame.width > 0 else { return }
                let share = min(max((tap.location.x - plotFrame.minX) / plotFrame.width, 0), 1)
                session.playback.scrub(to: share * durationMS / 1000)
            }
        )
    }
}

/// The point on the rate line the playhead has reached, enlarged. It moves
/// from point to point as strokes land. It is not labelled: the line is the
/// engine's per-cycle series, which can differ from the live rate above
/// (the last three stroke intervals) where a cycle was counted as two.
private struct CurrentRateMark: View {
    let proxy: ChartProxy
    let playback: PlaybackController
    let rate: StrokeRateSeries

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let plot = geometry[anchor]
                TimelineView(.animation) { _ in
                    let index = LiveFigures.currentRatePoint(timeMS: playback.timeS * 1000, in: rate)
                    ZStack {
                        if let index,
                           let x = proxy.position(forX: rate.points[index].tMS),
                           let y = proxy.position(forY: rate.points[index].smoothedRateSpm) {
                            Circle()
                                .fill(Color.accent)
                                .frame(width: 11, height: 11)
                                .overlay { Circle().strokeBorder(Color.inset, lineWidth: 2) }
                                .position(x: plot.minX + x, y: plot.minY + y)
                        }
                    }
                    .animation(playback.isPlaying ? .snappy(duration: 0.2) : nil, value: index)
                }
            }
        }
    }
}

/// A horizontal line, for the dashed legend swatch.
private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// Gridline values at the left edge, above each line. A line too close to
/// the top for its label goes without one, and on a short chart only every
/// other line is labelled.
private struct GridLabels: View {
    let proxy: ChartProxy
    let values: [Double]

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let plot = geometry[anchor]
                // On a short chart, label every other line so they don't touch.
                let spacing = values.count >= 2
                    ? abs((proxy.position(forY: values[1]) ?? 0) - (proxy.position(forY: values[0]) ?? 0))
                    : .infinity
                let every = spacing < 22 ? 2 : 1
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    if index % every == 0, let y = proxy.position(forY: value), plot.minY + y >= 16 {
                        // Fixed size: axis labels inside a fixed-height chart
                        // can't grow with Dynamic Type without covering it.
                        Text(Format.fixed(value, 0))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color.muted)
                            .position(x: plot.minX + 16, y: plot.minY + y - 8)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
