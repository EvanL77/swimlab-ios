import AnalysisEngine
import Charts
import SwiftUI

/// Tracking quality by the Phase 0 gate's definitions, with the wrist-signal
/// chart: wrist depth below the shoulders (torso lengths) for both wrists,
/// the active window, and each counted stroke. Up is deeper, so each stroke
/// is a peak. These are the same measures behind the patchy-tracking note
/// under the player, so the two can't disagree.
struct TrackingSection: View {
    @Environment(SwimSession.self) private var session
    let analysis: SwimSession.Analysis
    let strokes: StrokeSet

    private struct SignalPoint: Identifiable {
        let id: Int
        let segment: String
        let tMS: Double
        let value: Double
    }

    private struct StrokeTick: Identifiable {
        let id: Int
        let tMS: Double
        let label: String
        let flagged: Bool
    }

    var body: some View {
        let base = analysis.base
        let tracking = base.tracking
        Panel {
            PanelHeader(
                title: "Pose tracking",
                detail: "MediaPipe Pose · \(analysis.extraction.frames.count) frames at \(Format.fixed(analysis.extraction.fps, 0)) fps"
            ) {
                Label(tracking.ok ? "Tracking good" : "Tracking patchy", systemImage: tracking.ok ? "checkmark" : "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(tracking.ok ? Color.good : Color.warn)
                    .labelStyle(.titleAndIcon)
            }

            ChartWell { chart }
                .accessibilityElement()
                .accessibilityLabel("Wrist depth over time with detected strokes; tap to seek")
                .accessibilityValue("\(strokes.strokeCount) strokes marked")

            FlowLayout(spacing: 16) {
                LegendItem(text: "Left wrist") {
                    Capsule().fill(Color.leftWrist).frame(width: 16, height: 3)
                }
                LegendItem(text: "Right wrist") {
                    Capsule().fill(Color.rightWrist).frame(width: 16, height: 3)
                }
                LegendItem(text: "Stroke") {
                    Rectangle().fill(Color.muted).frame(width: 1, height: 12)
                }
                LegendItem(text: "Needs a check") {
                    Rectangle().fill(Color.warn.opacity(0.3)).frame(width: 12, height: 12)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.warn).frame(width: 2) }
                }
                LegendItem(text: "Outside active swim") {
                    Rectangle().fill(Color.shade).frame(width: 12, height: 12)
                }
                Text("Tap the chart to jump")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
            }
            .padding(.top, 8)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], alignment: .leading, spacing: 16) {
                MetricTile(label: "Pose found", value: "\(Format.fixed(tracking.posePct, 0))%", sub: "of the active swim")
                MetricTile(
                    label: "Left wrist",
                    value: "\(Format.fixed(tracking.left.pctOfPose, 0))%",
                    sub: "longest gap \(Format.fixed(tracking.left.longestGapS, 2)) s"
                )
                MetricTile(
                    label: "Right wrist",
                    value: "\(Format.fixed(tracking.right.pctOfPose, 0))%",
                    sub: "longest gap \(Format.fixed(tracking.right.longestGapS, 2)) s"
                )
                MetricTile(
                    label: "Rhythm strength",
                    value: base.periodSeconds.map { _ in Format.fixed(base.periodicityStrength, 2) },
                    sub: base.periodSeconds.map { "period \(Format.fixed($0, 2)) s" } ?? "none found"
                )
            }
            .padding(.top, 20)

            if let warning = Copy.trackingWarning(tracking) {
                Text(warning)
                    .font(.footnote)
                    .foregroundStyle(Color.warn)
                    .padding(.top, 16)
            }

            Rectangle().fill(Color.line).frame(height: 1).padding(.top, 20)

            Text(Copy.trackingNote(base))
                .font(.footnote)
                .foregroundStyle(Color.secondaryText)
                .padding(.top, 16)

        }
    }

    // MARK: - Chart data

    private var durationMS: Double {
        max(Double(analysis.extraction.frames.last?.tMS ?? 0), 1)
    }

    /// Each wrist's smoothed signal as line segments; the pen lifts wherever
    /// the wrist was not tracked.
    private func signalPoints(_ side: WristSide) -> [SignalPoint] {
        let frames = analysis.extraction.frames
        let signal = analysis.base.trace.wrist(side).smoothed
        var points: [SignalPoint] = []
        var segment = 0
        var penDown = false
        for (index, value) in signal.enumerated() where index < frames.count {
            guard value.isFinite else {
                penDown = false
                continue
            }
            if !penDown { segment += 1 }
            penDown = true
            points.append(SignalPoint(
                id: points.count,
                segment: "\(side.rawValue)\(segment)",
                tMS: Double(frames[index].tMS),
                value: value
            ))
        }
        return points
    }

    private var valueRange: ClosedRange<Double> {
        let values = (analysis.base.trace.left.smoothed + analysis.base.trace.right.smoothed).filter(\.isFinite)
        guard var low = values.min(), var high = values.max() else { return 0...1 }
        if high - low < 1e-6 { high = low + 1 }
        low = min(low, high)
        return low...high
    }

    /// Strokes waiting for a check get an amber tick.
    private var ticks: [StrokeTick] {
        var doubtful = Set<Double>()
        for flag in session.flags where flag.kind != .gap { doubtful.formUnion(flag.removeMS) }
        var counted = 0
        return strokes.events.enumerated().map { index, event in
            let first = counted + 1
            counted += event.strokeTimesMS.count
            return StrokeTick(
                id: index,
                tMS: event.tMS,
                label: counted > first ? "\(first)–\(counted)" : "\(counted)",
                flagged: event.strokeTimesMS.contains { doubtful.contains($0) }
            )
        }
    }

    private var chart: some View {
        let durationMS = durationMS
        let range = valueRange
        let ticks = ticks
        let gaps = session.flags.filter { $0.kind == .gap }
        return Chart {
            RectangleMark(xStart: .value("Time", 0), xEnd: .value("Time", strokes.activeStartMS))
                .foregroundStyle(Color.shade)
            RectangleMark(xStart: .value("Time", strokes.activeEndMS), xEnd: .value("Time", durationMS))
                .foregroundStyle(Color.shade)

            // A band over a suspicious gap.
            ForEach(gaps) { flag in
                RectangleMark(xStart: .value("Time", flag.startMS ?? flag.tMS), xEnd: .value("Time", flag.endMS ?? flag.tMS))
                    .foregroundStyle(Color.warn.opacity(0.16))
            }

            ForEach(ticks) { tick in
                RuleMark(x: .value("Time", tick.tMS))
                    .lineStyle(StrokeStyle(lineWidth: tick.flagged ? 2 : 1))
                    .foregroundStyle(tick.flagged ? Color.warn : Color.white.opacity(0.16))
            }

            ForEach(signalPoints(.left)) { point in
                LineMark(x: .value("Time", point.tMS), y: .value("Depth", point.value), series: .value("Segment", point.segment))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                    .foregroundStyle(Color.leftWrist)
            }
            ForEach(signalPoints(.right)) { point in
                LineMark(x: .value("Time", point.tMS), y: .value("Depth", point.value), series: .value("Segment", point.segment))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                    .foregroundStyle(Color.rightWrist)
            }
        }
        .chartXScale(domain: 0...durationMS)
        .chartYScale(domain: range)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .padding(EdgeInsets(top: 20, leading: 6, bottom: 6, trailing: 6))
        .chartOverlay { proxy in
            ZStack {
                StrokeLabels(proxy: proxy, ticks: ticks.map { ($0.tMS, $0.label, $0.flagged) })
                ChartPlayhead(proxy: proxy, playback: session.playback)
            }
        }
    }
}

/// Stroke numbers along the top of the wrist chart. Labels near either edge
/// shift inward rather than clip.
private struct StrokeLabels: View {
    let proxy: ChartProxy
    let ticks: [(tMS: Double, label: String, flagged: Bool)]

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let plot = geometry[anchor]
                Canvas { context, size in
                    // Flagged strokes are labelled first; any other label
                    // that would touch one already placed is left out.
                    var placed: [ClosedRange<CGFloat>] = []
                    let ordered = ticks.filter(\.flagged) + ticks.filter { !$0.flagged }
                    for tick in ordered {
                        guard let x = proxy.position(forX: tick.tMS) else { continue }
                        let text = context.resolve(
                            Text(tick.label)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(tick.flagged ? Color.warn : Color.muted)
                        )
                        let half = text.measure(in: size).width / 2
                        let center = min(max(plot.minX + x, half), size.width - half)
                        let span = (center - half - 3)...(center + half + 3)
                        guard !placed.contains(where: { $0.overlaps(span) }) else { continue }
                        context.draw(text, at: CGPoint(x: center, y: 10), anchor: .center)
                        placed.append(span)
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}

/// Opened from the tracking dot in the navigation bar: how well the pose was
/// tracked, the wrist chart behind the count, and the landmark export.
struct TrackingDetailsSheet: View {
    @Environment(SwimSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let analysis: SwimSession.Analysis
    let strokes: StrokeSet

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TrackingSection(analysis: analysis, strokes: strokes)
                    if let exportURL = session.exportURL {
                        ShareLink(item: exportURL) {
                            Label("Export landmarks", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(16)
            }
            .background(Color.bg.ignoresSafeArea())
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.bg)
    }
}
