import AnalysisEngine
import SwiftUI

/// Where the count is doubtful, the swimmer decides. The bar holds the time
/// bar, the state of the review, one question at a time with its answers,
/// and, in edit mode, the buttons that add or remove a stroke at the playhead.
struct ReviewBar: View {
    @Environment(SwimSession.self) private var session
    let strokes: StrokeSet

    var body: some View {
        let flags = session.flags
        let flag = session.currentFlag
        VStack(alignment: .leading, spacing: 12) {
            TimelineBar(strokes: strokes, flags: flags, playback: session.playback)

            VStack(alignment: .leading, spacing: 4) {
                Text(status(flags: flags, flag: flag))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(flags.isEmpty ? Color.good : Color.warn)
                if let question = question(flags: flags, flag: flag) {
                    Text(question)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)

            FlowLayout(spacing: 8) {
                if session.editMode, flag == nil, !flags.isEmpty {
                    Button("Review") { session.startReview() }
                        .buttonStyle(.primaryControl)
                }
                if let flag {
                    Button(Copy.yes(flag)) { session.answerFlag(yes: true) }
                        .buttonStyle(.control)
                    Button(Copy.no(flag)) { session.answerFlag(yes: false) }
                        .buttonStyle(.control)
                    Button("Replay") { session.replayFlag() }
                        .buttonStyle(.control)
                    if flags.count >= 2 {
                        Button("Skip") { session.skipFlag() }
                            .buttonStyle(.control)
                    }
                }
                // A pencil while viewing; in edit mode the same button reads "Done".
                if session.editMode {
                    Button("Done") { session.toggleEditMode() }
                        .buttonStyle(.control)
                        .accessibilityLabel("Done editing")
                } else {
                    Button {
                        session.toggleEditMode()
                    } label: {
                        Image(systemName: "pencil").font(.body.weight(.medium))
                    }
                    .buttonStyle(.iconControl)
                    .accessibilityLabel("Edit strokes")
                }
            }

            if session.editMode {
                Rectangle().fill(Color.line).frame(height: 1)
                FlowLayout(spacing: 8) {
                    Button("Add stroke here") { session.addStrokeAtPlayhead() }
                        .buttonStyle(.control)
                    TimelineView(.animation(minimumInterval: 0.1)) { _ in
                        Button("Remove stroke here") { session.removeStrokeAtPlayhead() }
                            .buttonStyle(.control)
                            .disabled(session.strokeNearPlayhead(timeS: session.playback.timeS) == nil)
                    }
                    if session.hasEdits {
                        Button("Undo all") { session.undoAllEdits() }
                            .buttonStyle(.control)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Radius.panel))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Color.line, lineWidth: 1)
        }
        .sensoryFeedback(.impact, trigger: session.correctionCount)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Check the stroke count")
    }

    private func status(flags: [StrokeFlag], flag: StrokeFlag?) -> String {
        if let flag {
            return "Check \(session.reviewIndex + 1) of \(flags.count) at \(Format.clock(flag.tMS / 1000))"
        }
        if !flags.isEmpty {
            return "\(flags.count) \(flags.count == 1 ? "spot" : "spots") to check"
        }
        return session.hasEdits ? "No spots left to check" : "No doubtful strokes found"
    }

    private func question(flags: [StrokeFlag], flag: StrokeFlag?) -> String? {
        if let flag { return Copy.question(flag) }
        guard !flags.isEmpty else { return nil }
        return "The count may be off where strokes were faint or oddly spaced."
            + (session.editMode ? "" : " Use the pencil to check.")
    }
}

/// Lays children out in rows, wrapping to the next when one is full: the
/// review buttons need this, since their labels change with the question.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(subviews, width: bounds.width)
        for (subview, origin) in zip(subviews, rows.origins) {
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(width: min(subview.sizeThatFits(.unspecified).width, bounds.width), height: nil)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (origins, widest, y + rowHeight)
    }
}
