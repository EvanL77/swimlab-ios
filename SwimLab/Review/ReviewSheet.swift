import AnalysisEngine
import SwiftUI

/// The way into review, beside the tabs: amber with the number of spots to
/// check while any are open, grey "Reviewed" once they are all answered.
/// Hidden when nothing was doubtful and nothing was changed.
struct ReviewButton: View {
    @Environment(SwimSession.self) private var session

    var body: some View {
        switch session.reviewStatus {
        case .none:
            EmptyView()
        case .open(let count):
            button(text: "\(count) to check", tint: .warn) {
                Circle().fill(Color.warn).frame(width: 8, height: 8)
            }
            .accessibilityLabel("\(count) \(count == 1 ? "spot" : "spots") to check")
            .accessibilityHint("Opens review")
        case .reviewed:
            button(text: "Reviewed", tint: .secondaryText) {
                Image(systemName: "checkmark").font(.caption.weight(.semibold))
            }
            .accessibilityLabel("Reviewed, \(session.history.count) \(session.history.count == 1 ? "correction" : "corrections")")
            .accessibilityHint("Shows your corrections")
        }
    }

    private func button(text: String, tint: Color, @ViewBuilder icon: () -> some View) -> some View {
        Button {
            session.openReview()
        } label: {
            HStack(spacing: 6) {
                icon()
                Text(text).lineLimit(1)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(Color.control, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Review, in a short sheet so the swimmer stays in view above it. It shows
/// one doubtful spot at a time while the video loops it slowly, with two
/// answers; answering applies at once and moves on. Once every spot is
/// answered it lists the corrections, each with its own Undo.
struct ReviewSheet: View {
    @Environment(SwimSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let flag = session.currentFlag {
                question(flag)
                    .id(flag.id)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            } else {
                summary
            }
        }
        .animation(.snappy(duration: 0.25), value: session.currentFlag?.id)
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sensoryFeedback(.impact(weight: .light), trigger: session.history.count)
        .presentationDetents([.height(214), .medium])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(214)))
        .presentationBackground(Color.panel)
        .presentationDragIndicator(.visible)
    }

    // MARK: - One spot

    private func question(_ flag: StrokeFlag) -> some View {
        let flags = session.flags
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(location(of: flag))
                    .font(.headline)
                    .foregroundStyle(Color.text)
                Spacer(minLength: 8)
                if flags.count > 1 {
                    Text("\(session.reviewIndex + 1) of \(flags.count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondaryText)
                    stepButton("chevron.left", label: "Previous spot") { session.showFlag(at: session.reviewIndex - 1) }
                    stepButton("chevron.right", label: "Next spot") { session.showFlag(at: session.reviewIndex + 1) }
                }
            }
            .accessibilityElement(children: .contain)

            Text(Copy.question(flag))
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                answer(Copy.yes(flag)) { session.answerFlag(yes: true) }
                answer(Copy.no(flag)) { session.answerFlag(yes: false) }
            }

            HStack(spacing: 16) {
                if flags.count > 1 {
                    Button("Skip") { session.skipFlag() }
                }
                Spacer(minLength: 0)
                Button {
                    session.loopCurrentFlag()
                } label: {
                    Label(session.playback.isLooping ? "Looping" : "Replay", systemImage: "arrow.counterclockwise")
                }
                .disabled(session.playback.isLooping)
                Button {
                    session.playback.setSpeed(session.playback.speed < 1 ? 1 : 0.25)
                } label: {
                    Text(PlayerControls.speedLabel(session.playback.speed))
                        .monospacedDigit()
                        .frame(minWidth: 44)
                }
                .accessibilityLabel("Playback speed")
                .accessibilityValue(PlayerControls.speedLabel(session.playback.speed))
            }
            .font(.subheadline.weight(.medium))
            .tint(Color.accent)
        }
    }

    /// "Stroke 4 · 0:07.5", or for a gap, the strokes it lies between.
    private func location(of flag: StrokeFlag) -> String {
        let times = session.strokes?.strokeTimesMS ?? []
        if flag.kind == .gap {
            let before = times.count { $0 <= (flag.startMS ?? flag.tMS) }
            return "Strokes \(before)–\(before + 1) · \(Format.clock(flag.tMS / 1000))"
        }
        let number = times.count { $0 <= flag.tMS }
        return "Stroke \(number) · \(Format.clock(flag.tMS / 1000))"
    }

    private func answer(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.body.weight(.medium))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .tint(Color.text)
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accent)
        .accessibilityLabel(label)
    }

    // MARK: - All answered

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.history.isEmpty ? "Nothing to check" : "All checked")
                        .font(.headline)
                        .foregroundStyle(Color.text)
                    Text(summaryLine)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer(minLength: 8)
                Button("Done") { dismiss() }
                    .font(.body.weight(.semibold))
                    .tint(Color.accent)
            }
            ScrollView {
                CorrectionList()
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var summaryLine: String {
        let count = session.strokes?.strokeCount ?? 0
        let corrections = session.history.count
        return "\(count) strokes"
            + (corrections == 0 ? "" : " · \(corrections) \(corrections == 1 ? "correction" : "corrections")")
    }
}

/// Every correction in the order made, each with its own Undo. Tapping one
/// moves the video there.
struct CorrectionList: View {
    @Environment(SwimSession.self) private var session

    var body: some View {
        VStack(spacing: 0) {
            ForEach(session.history.reversed()) { correction in
                HStack(spacing: 12) {
                    Button {
                        session.playback.scrub(to: correction.atMS / 1000)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: icon(correction.action))
                                .foregroundStyle(tint(correction.action))
                                .frame(width: 20)
                            Text(correction.label)
                                .foregroundStyle(Color.text)
                            Spacer(minLength: 8)
                            Text(Format.clock(correction.atMS / 1000))
                                .font(.figure(.subheadline))
                                .foregroundStyle(Color.secondaryText)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(correction.label) at \(Format.clock(correction.atMS / 1000))")
                    .accessibilityHint("Moves the video there")

                    Button("Undo") { session.undo(correction) }
                        .font(.subheadline.weight(.medium))
                        .tint(Color.accent)
                        .accessibilityLabel("Undo \(correction.label.lowercased())")
                }
                .font(.subheadline)
                .frame(minHeight: 44)
                if correction.id != session.history.first?.id {
                    Rectangle().fill(Color.line).frame(height: 1)
                }
            }
        }
    }

    private func icon(_ action: Correction.Action) -> String {
        switch action {
        case .add: "plus.circle.fill"
        case .remove: "minus.circle.fill"
        case .keep: "checkmark.circle.fill"
        }
    }

    private func tint(_ action: Correction.Action) -> Color {
        switch action {
        case .add: .accent
        case .remove: .warn
        case .keep: .secondaryText
        }
    }
}
