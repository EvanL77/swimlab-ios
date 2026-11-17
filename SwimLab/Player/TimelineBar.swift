import AnalysisEngine
import SwiftUI

/// The time bar under the video: drag to scrub, with every counted stroke as
/// a tick, spots waiting for a check in amber, the part outside the swim
/// dimmed, and the playhead. The buttons either side step one tracked frame.
struct TimelineBar: View {
    let strokes: StrokeSet
    let flags: [StrokeFlag]
    let playback: PlaybackController

    private static let pad: CGFloat = 8
    private static let frameStepS = 1.0 / MediaPipePoseExtractor.sampleFPS

    var body: some View {
        HStack(spacing: 8) {
            Button {
                playback.step(by: -Self.frameStepS)
            } label: {
                Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.iconControl)
            .accessibilityLabel("Back one frame")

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
                            playback.scrub(to: min(max(share, 0), 1) * playback.durationS)
                        }
                )
            }
            .frame(height: 44)
            .background(Color.inset, in: RoundedRectangle(cornerRadius: Radius.inset))
            .clipShape(RoundedRectangle(cornerRadius: Radius.inset))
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

            Button {
                playback.step(by: Self.frameStepS)
            } label: {
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.iconControl)
            .accessibilityLabel("Forward one frame")
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, currentS: Double) {
        let durationMS = max(playback.durationS * 1000, 1)
        func x(_ ms: Double) -> CGFloat {
            Self.pad + CGFloat(ms / durationMS) * (size.width - 2 * Self.pad)
        }
        let height = size.height

        context.fill(Path(CGRect(x: 0, y: 0, width: x(strokes.activeStartMS), height: height)), with: .color(.shade))
        let endX = x(strokes.activeEndMS)
        context.fill(Path(CGRect(x: endX, y: 0, width: max(0, size.width - endX), height: height)), with: .color(.shade))

        var doubtful = Set<Double>()
        for flag in flags {
            if flag.kind == .gap, let start = flag.startMS, let end = flag.endMS {
                context.fill(
                    Path(CGRect(x: x(start), y: 0, width: x(end) - x(start), height: height)),
                    with: .color(.warn.opacity(0.22))
                )
            } else {
                doubtful.formUnion(flag.removeMS)
            }
        }

        for time in strokes.strokeTimesMS {
            var tick = Path()
            tick.move(to: CGPoint(x: x(time), y: height * 0.3))
            tick.addLine(to: CGPoint(x: x(time), y: height * 0.7))
            context.stroke(
                tick,
                with: .color(doubtful.contains(time) ? .warn : .secondaryText),
                style: StrokeStyle(lineWidth: 2, lineCap: .round)
            )
        }

        let playheadX = x(currentS * 1000)
        var playhead = Path()
        playhead.move(to: CGPoint(x: playheadX, y: 4))
        playhead.addLine(to: CGPoint(x: playheadX, y: height - 4))
        context.stroke(playhead, with: .color(.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        context.fill(Path(ellipseIn: CGRect(x: playheadX - 5, y: 1, width: 10, height: 10)), with: .color(.accent))
    }
}
