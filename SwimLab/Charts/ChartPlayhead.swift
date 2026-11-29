import Charts
import SwiftUI

/// The playhead over a chart, and tap-to-seek. It sits in the chart's overlay
/// so the chart itself is drawn once and only this line moves with playback.
/// A chart that seeks by its own selection gesture turns `seeksOnTap` off.
struct ChartPlayhead: View {
    let proxy: ChartProxy
    let playback: PlaybackController
    var seeksOnTap = true

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let plot = geometry[anchor]
                TimelineView(.animation) { _ in
                    let now = playback.timeS
                    if let x = proxy.position(forX: now * 1000) {
                        Rectangle()
                            .fill(Color.text)
                            .frame(width: 2, height: geometry.size.height)
                            .position(x: plot.minX + x, y: geometry.size.height / 2)
                    }
                }
                .allowsHitTesting(false)

                if seeksOnTap {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture().onEnded { tap in
                                guard let timeMS: Double = proxy.value(atX: tap.location.x - plot.minX) else { return }
                                playback.seek(to: timeMS / 1000)
                            }
                        )
                }
            }
        }
    }
}

/// The inset well both charts sit in.
struct ChartWell<Content: View>: View {
    var height: CGFloat = 184
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(height: height)
            .background(Color.inset, in: RoundedRectangle(cornerRadius: Radius.inset))
            .clipShape(RoundedRectangle(cornerRadius: Radius.inset))
    }
}

struct PanelHeader<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.text)
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.bottom, 16)
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(title: String, detail: String) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}
