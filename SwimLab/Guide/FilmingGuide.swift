import SwiftUI

/// What footage the counter can read, shown before the first import. The
/// limits here are the ones the tracking card warns about afterwards.
struct FilmingGuide: View {
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss

    private struct Tip: Identifiable {
        let id: Int
        let title: String
        let detail: String
    }

    private let tips = [
        Tip(id: 1, title: "Film from the side, at deck level",
            detail: "Stand level with the swimmer and face the lane square on. The counter reads the wrists dropping below the shoulders, which only shows from the side."),
        Tip(id: 2, title: "Keep the swimmer large in frame",
            detail: "Fill the width of the picture with the swimmer. A small or distant swimmer is lost between frames, and strokes go missing in the gaps."),
        Tip(id: 3, title: "Hold the phone steady",
            detail: "Let the swimmer cross the frame, without panning to follow. Rest the phone on something if you can."),
        Tip(id: 4, title: "One swimmer, one length",
            detail: "Film a single length of freestyle with a clear view of one swimmer. Turns, other lanes and cuts between camera angles are not handled."),
        Tip(id: 5, title: "Use the original video",
            detail: "Screen recordings and broadcast footage track poorly. A clip filmed on this phone works best."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Filming a clip SwimLab can count")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("Each hand entry counts as one stroke. The count is only as good as the pose tracking, so the footage matters.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondaryText)
                }

                VStack(alignment: .leading, spacing: 20) {
                    ForEach(tips) { tip in
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text("\(tip.id)")
                                .font(.figure(.title3))
                                .foregroundStyle(Color.accent)
                                .frame(width: 20, alignment: .leading)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tip.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.text)
                                Text(tip.detail)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Text("When tracking is patchy, SwimLab says so and marks the spots worth checking. You can add or remove strokes yourself. Video stays on this iPhone; nothing is uploaded.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)

                Button {
                    onDone()
                    dismiss()
                } label: {
                    Text("Got it").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .foregroundStyle(Color.onAccent)
            }
            .padding(24)
        }
        .background(Color.bg.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .onDisappear(perform: onDone)
    }
}
