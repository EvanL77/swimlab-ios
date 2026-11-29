import AnalysisEngine
import SwiftUI

/// The Strokes tab: every counted stroke with its time, the interval since
/// the one before, and where it came from. Tapping a row moves the video to
/// that stroke; the row the playhead has reached is marked. Above the list,
/// adding or removing a stroke at the playhead; below it, every correction
/// with its own Undo.
struct StrokeList: View {
    @Environment(SwimSession.self) private var session
    let strokes: StrokeSet

    var body: some View {
        let times = strokes.strokeTimesMS
        let sources = StrokeSource.byTime(estimatedMS: session.estimatedMS, flags: session.flags, addedMS: session.addedMS, keptMS: session.keptMS)
        let playback = session.playback
        VStack(alignment: .leading, spacing: 12) {
            editControls
            list(times: times, sources: sources, playback: playback)
            if session.hasEdits {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your corrections")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityAddTraits(.isHeader)
                    CorrectionList()
                }
                .padding(.top, 4)
            }
        }
    }

    /// Add at the playhead, or remove the stroke nearest it. Labelled with
    /// the time so it is clear where the change lands.
    private var editControls: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let nowS = session.playback.timeS
            let nearest = session.strokeNearPlayhead(timeS: nowS)
            HStack(spacing: 10) {
                Button {
                    session.addStrokeAtPlayhead()
                } label: {
                    Label("Add at \(Format.clock(nowS))", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                Button {
                    session.removeStrokeAtPlayhead()
                } label: {
                    Label(
                        nearest.map { "Remove \(Format.clock($0 / 1000))" } ?? "Remove",
                        systemImage: "minus"
                    )
                    .frame(maxWidth: .infinity)
                }
                .disabled(nearest == nil)
            }
            .labelStyle(.titleAndIcon)
            .font(.subheadline.weight(.medium).monospacedDigit())
            .buttonStyle(.bordered)
            .controlSize(.large)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }

    private func list(times: [Double], sources: [Double: StrokeSource], playback: PlaybackController) -> some View {
        VStack(spacing: 0) {
            header
            // Ten times a second is plenty for which row is current.
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let reached = times.count { $0 <= playback.timeS * 1000 }
                LazyVStack(spacing: 0) {
                    ForEach(Array(times.enumerated()), id: \.offset) { index, time in
                        Button {
                            playback.scrub(to: time / 1000)
                        } label: {
                            row(
                                number: index + 1,
                                timeMS: time,
                                intervalS: index > 0 ? (time - times[index - 1]) / 1000 : nil,
                                source: sources[time] ?? .auto,
                                current: index + 1 == reached
                            )
                        }
                        .buttonStyle(.plain)
                        if index < times.count - 1 {
                            Rectangle().fill(Color.line).frame(height: 1)
                        }
                    }
                }
            }
        }
        .background(Color.inset, in: RoundedRectangle(cornerRadius: Radius.inset))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("#").frame(width: 28, alignment: .leading)
            Text("Time").frame(maxWidth: .infinity, alignment: .leading)
            Text("Interval").frame(maxWidth: .infinity, alignment: .leading)
            Text("Source").frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.caption)
        .foregroundStyle(Color.muted)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }

    private func row(number: Int, timeMS: Double, intervalS: Double?, source: StrokeSource, current: Bool) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .foregroundStyle(current ? Color.accent : Color.secondaryText)
                .frame(width: 28, alignment: .leading)
            Text(Format.clock(timeMS / 1000))
                .foregroundStyle(Color.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(intervalS.map { "\(Format.fixed($0, 2)) s" } ?? "—")
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                if source == .kept {
                    Image(systemName: "checkmark").font(.caption2.weight(.bold))
                }
                Text(source.label)
            }
            .font(.footnote)
            .foregroundStyle(source == .doubtful ? Color.warn : source == .added ? Color.accent : source == .kept ? Color.text : Color.muted)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.figure(.subheadline))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(current ? Color.white.opacity(0.05) : .clear)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stroke \(number) at \(Format.clock(timeMS / 1000))")
        .accessibilityValue(
            [intervalS.map { "\(Format.fixed($0, 2)) seconds after the last" }, source == .auto ? nil : source.label]
                .compactMap { $0 }
                .joined(separator: ", ")
        )
        .accessibilityHint("Moves the video to this stroke")
    }
}
