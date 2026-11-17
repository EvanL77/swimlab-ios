import AnalysisEngine
import Charts
import SwiftUI

/// Stroke rate through the swim, on the same time axis as the wrist chart: a
/// dot per stroke, the 3-stroke rate as the line (what the live readout
/// shows), and the whole-swim average dashed. Hidden when there are too few
/// strokes to draw a line.
struct RateSection: View {
    @Environment(SwimSession.self) private var session
    let analysis: SwimSession.Analysis
    let strokes: StrokeSet
    let rate: StrokeRateSeries

    private struct LinePoint: Identifiable {
        let id: Int
        let run: Int
        let tMS: Double
        let rate: Double
    }

    var body: some View {
        Panel {
            PanelHeader(title: "Stroke rate", detail: "Strokes per minute through the swim")

            ChartWell { chart }
                .accessibilityElement()
                .accessibilityLabel("Stroke rate over time; tap to seek")
                .accessibilityValue(chartSummary)

            FlowLayout(spacing: 16) {
                LegendItem(text: "Rate over the last 3 strokes") {
                    Capsule().fill(Color.accent).frame(width: 16, height: 3)
                }
                LegendItem(text: "Each stroke") {
                    Circle().fill(Color.muted).frame(width: 6, height: 6)
                }
                LegendItem(text: "Average") {
                    Line().stroke(Color.secondaryText, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(width: 16, height: 1)
                }
                Text("Tap the chart to jump")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
            }
            .padding(.top, 8)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], alignment: .leading, spacing: 16) {
                MetricTile(
                    label: "Average",
                    value: strokes.rateSpm.flatMap { $0 != 0 ? Format.fixed($0, 0) : nil },
                    unit: "/min",
                    sub: "whole swim"
                )
                MetricTile(
                    label: "Range",
                    value: rangeText,
                    unit: "/min",
                    sub: "slowest to fastest"
                )
                MetricTile(
                    label: "Tempo variation",
                    value: rate.variationPct.map { Format.fixed($0, 0) },
                    unit: "%",
                    sub: "lower is steadier"
                )
                MetricTile(
                    label: "Start to finish",
                    value: rate.fadePct.map(Format.signed),
                    unit: "%",
                    sub: fadeSub
                )
            }
            .padding(.top, 20)

            if let note = Copy.rateNote(strokes: strokes, base: analysis.base) {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.top, 16)
            }
        }
    }

    private var rangeText: String? {
        guard let low = rate.minRateSpm, let high = rate.maxRateSpm else { return nil }
        return "\(Format.fixed(low, 0))–\(Format.fixed(high, 0))"
    }

    private var fadeSub: String {
        guard let start = rate.startRateSpm, let end = rate.endRateSpm else {
            return "too few strokes tracked to compare"
        }
        return "\(Format.fixed(start, 0)) to \(Format.fixed(end, 0)) /min, first third to last"
    }

    private var chartSummary: String {
        guard let range = rangeText else { return "No rate measured" }
        return "\(rate.points.count) points, \(range) strokes per minute"
    }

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
                    .symbolSize(28)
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
        .padding(.horizontal, 6)
        .padding(.vertical, 12)
        .chartOverlay { proxy in
            ZStack {
                GridLabels(proxy: proxy, values: gridValues)
                ChartPlayhead(proxy: proxy, playback: session.playback)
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

/// Gridline values at the left edge, above each line, or below it where the
/// line is too close to the top to fit one above.
private struct GridLabels: View {
    let proxy: ChartProxy
    let values: [Double]

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let plot = geometry[anchor]
                ForEach(values, id: \.self) { value in
                    if let y = proxy.position(forY: value) {
                        let lineY = plot.minY + y
                        Text(Format.fixed(value, 0))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Color.muted)
                            .position(x: plot.minX + 16, y: lineY < 16 ? lineY + 8 : lineY - 8)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
