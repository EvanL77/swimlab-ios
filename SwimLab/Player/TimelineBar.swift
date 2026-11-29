import AnalysisEngine
import SwiftUI

/// The time bar under the video: drag to scrub, with every counted stroke as
/// a tick, the part outside the swim dimmed, and the playhead. A light tap of
/// haptics marks each stroke the playhead crosses while scrubbing.
///
/// Ticks say where each stroke came from:
/// - auto: a solid light tick, found by the counter
/// - estimated: a hollow tick, the second stroke of a cycle when only one arm
///   was tracked; its time is a midpoint, not a seen hand entry
/// - added: an aqua tick, added by the swimmer
/// - doubtful: amber, waiting for a check (gaps are an amber band)
/// - kept: a bright tick with a dot on top, checked in review and kept
struct TimelineBar: View {
    let strokes: StrokeSet
    let flags: [StrokeFlag]
    let addedMS: [Double]
    var keptMS: [Double] = []
    var estimatedMS: [Double] = []
    let playback: PlaybackController

    /// Strokes before the playhead while scrubbing; a change is a crossing.
    @State private var strokesBehind = 0

    private static let pad: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation) { _ in
                // Read the time out here so each redraw captures a new value.
                let now = playback.timeS
                Canvas { context, size in
                    draw(in: &context, size: size, currentS: now)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let share = (value.location.x - Self.pad) / (geometry.size.width - 2 * Self.pad)
                        let timeS = min(max(share, 0), 1) * playback.durationS
                        playback.scrub(to: timeS)
                        strokesBehind = strokes.strokeTimesMS.count { $0 <= timeS * 1000 }
                    }
            )
        }
        .frame(height: 36)
        .sensoryFeedback(.selection, trigger: strokesBehind)
        .accessibilityElement()
        .accessibilityLabel("Video position; strokes are marked")
        .accessibilityValue(Format.clock(playback.timeS))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: playback.step(by: 0.5)
            case .decrement: playback.step(by: -0.5)
            @unknown default: break
            }
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, currentS: Double) {
        let durationMS = max(playback.durationS * 1000, 1)
        func x(_ ms: Double) -> CGFloat {
            Self.pad + CGFloat(ms / durationMS) * (size.width - 2 * Self.pad)
        }
        let height = size.height
        let track = CGRect(x: Self.pad, y: height / 2 - 1, width: size.width - 2 * Self.pad, height: 2)

        // The track, brighter over the active swim.
        context.fill(Path(roundedRect: track, cornerRadius: 1), with: .color(.line))
        let swim = CGRect(x: x(strokes.activeStartMS), y: track.minY, width: x(strokes.activeEndMS) - x(strokes.activeStartMS), height: 2)
        context.fill(Path(swim), with: .color(.controlLine))

        for flag in flags where flag.kind == .gap {
            if let start = flag.startMS, let end = flag.endMS {
                context.fill(
                    Path(roundedRect: CGRect(x: x(start), y: height * 0.2, width: x(end) - x(start), height: height * 0.6), cornerRadius: 3),
                    with: .color(.warn.opacity(0.22))
                )
            }
        }

        let kinds = StrokeSource.byTime(estimatedMS: estimatedMS, flags: flags, addedMS: addedMS, keptMS: keptMS)
        for time in strokes.strokeTimesMS {
            let kind = kinds[time] ?? .auto
            let rect = CGRect(x: x(time) - 1.5, y: height * 0.22, width: 3, height: height * 0.56)
            let tick = Path(roundedRect: rect, cornerRadius: 1.5)
            switch kind {
            case .auto:
                context.fill(tick, with: .color(.secondaryText))
            case .estimated:
                context.stroke(tick, with: .color(.secondaryText), lineWidth: 1)
            case .added:
                context.fill(tick, with: .color(.accent))
            case .doubtful:
                context.fill(tick, with: .color(.warn))
            case .kept:
                // Brighter than a plain tick, with a dot on top: looked at
                // in review and kept.
                context.fill(tick, with: .color(.text))
                context.fill(Path(ellipseIn: CGRect(x: x(time) - 2.5, y: rect.minY - 7, width: 5, height: 5)), with: .color(.text))
            }
        }

        let playheadX = x(currentS * 1000)
        var playhead = Path()
        playhead.move(to: CGPoint(x: playheadX, y: 2))
        playhead.addLine(to: CGPoint(x: playheadX, y: height - 2))
        context.stroke(playhead, with: .color(.text), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }
}

/// Where a counted stroke came from, for the timeline ticks and the stroke
/// list.
enum StrokeSource {
    /// Found by the counter.
    case auto
    /// The second stroke of a cycle when only one arm was tracked; its time
    /// is a midpoint, not a seen hand entry.
    case estimated
    /// Added by the swimmer.
    case added
    /// Waiting for a check.
    case doubtful
    /// Looked at in review and kept as counted.
    case kept

    var label: String {
        switch self {
        case .auto: "Counted"
        case .estimated: "Estimated"
        case .added: "Added"
        case .doubtful: "To check"
        case .kept: "Kept"
        }
    }

    /// Each stroke time that is not plainly counted, with its source.
    static func byTime(estimatedMS: [Double], flags: [StrokeFlag], addedMS: [Double], keptMS: [Double]) -> [Double: StrokeSource] {
        var kinds: [Double: StrokeSource] = [:]
        for time in estimatedMS { kinds[time] = .estimated }
        for time in keptMS { kinds[time] = .kept }
        for time in addedMS { kinds[time] = .added }
        for flag in flags where flag.kind != .gap {
            for time in flag.removeMS { kinds[time] = .doubtful }
        }
        return kinds
    }
}
