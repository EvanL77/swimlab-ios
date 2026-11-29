import SwiftUI

/// The web app's design tokens: deep-water navy surfaces with pool aqua as
/// the one accent. Blue and orange always mean left and right wrist. The
/// colours live in the asset catalog under the names the web stylesheet uses,
/// and Xcode generates `Color.bg`, `Color.panel` and the rest from it; the
/// ones below are those whose names would collide with SwiftUI's own.
extension Color {
    static let secondaryText = Color("secondary")
    static let leftWrist = Color("left")
    static let rightWrist = Color("right")
    /// Dimming over the part of a chart or the timeline outside the swim.
    static let shade = Color.white.opacity(0.06)
}

extension Font {
    /// Race-clock figures: every count and time is tabular mono.
    static func figure(_ style: Font.TextStyle) -> Font {
        .system(style, design: .monospaced, weight: .medium)
    }
}

enum Radius {
    static let panel: CGFloat = 12
    static let control: CGFloat = 10
    static let inset: CGFloat = 8
}

/// The web `.button`: 44 points tall, control fill, hairline border. The
/// primary variant is the aqua call to action.
struct ControlButtonStyle: ButtonStyle {
    var primary = false
    /// A square 44-point icon button (`.button.step`).
    var square = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(primary ? Color.onAccent : Color.text)
            .padding(.horizontal, square ? 0 : 16)
            .frame(minWidth: 44, minHeight: 44)
            .background(primary ? Color.accent : Color.control, in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.control)
                    .strokeBorder(primary ? Color.accent : Color.controlLine, lineWidth: 1)
            }
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: Radius.control))
    }
}

extension ButtonStyle where Self == ControlButtonStyle {
    static var control: ControlButtonStyle { ControlButtonStyle() }
    static var primaryControl: ControlButtonStyle { ControlButtonStyle(primary: true) }
    static var iconControl: ControlButtonStyle { ControlButtonStyle(square: true) }
}

/// The web `.panel`.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Radius.panel))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Color.line, lineWidth: 1)
            }
    }
}

/// One figure in a `.metrics` grid: label, mono value with a unit, and a
/// line of context. A missing value shows a dash and no unit.
struct MetricTile: View {
    let label: String
    let value: String?
    var unit: String?
    var sub: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(Color.secondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "—")
                    .font(.figure(.title2))
                    .foregroundStyle(Color.text)
                if let unit, value != nil {
                    Text(unit)
                        .font(.footnote)
                        .foregroundStyle(Color.muted)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if let sub {
                Text(sub)
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A legend entry: a small swatch and its meaning.
struct LegendItem<Swatch: View>: View {
    let text: String
    @ViewBuilder var swatch: Swatch

    var body: some View {
        HStack(spacing: 8) {
            swatch
            Text(text)
                .font(.caption)
                .foregroundStyle(Color.muted)
        }
    }
}

enum Format {
    /// m:ss.s, the way a race clock reads. The live clock floors; a settled
    /// swim time rounds.
    static func clock(_ seconds: Double, rounded: Bool = false) -> String {
        let scaled = seconds * 10
        let tenths = Int(rounded ? (scaled + 0.5).rounded(.down) : scaled.rounded(.down))
        let secondsPart = Double(tenths % 600) / 10
        return "\(tenths / 600):" + (secondsPart < 10 ? "0" : "") + String(format: "%.1f", secondsPart)
    }

    static func fixed(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value)
    }

    /// A minus sign, not a hyphen, and an explicit plus: the sign is the point.
    static func signed(_ value: Double) -> String {
        (value < 0 ? "−" : "+") + fixed(abs(value), 0)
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
