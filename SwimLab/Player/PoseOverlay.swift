import AnalysisEngine
import SwiftUI

/// The pose drawn over the video for the frame nearest the playhead. Arms
/// mode keeps to the shoulder-elbow-wrist lines, which is where a stroke
/// shows; the wrists take their colours from the chart.
struct PoseOverlay: View {
    let extraction: PoseExtractionResult
    let mode: OverlayMode
    let playback: PlaybackController

    private static let connections: [(LandmarkName, LandmarkName)] = [
        (.leftShoulder, .rightShoulder),
        (.leftShoulder, .leftElbow),
        (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow),
        (.rightElbow, .rightWrist),
        (.leftShoulder, .leftHip),
        (.rightShoulder, .rightHip),
        (.leftHip, .rightHip),
    ]
    private static let armConnections = Array(connections[1...4])
    private static let armPoints: Set<LandmarkName> = [
        .leftShoulder, .leftElbow, .leftWrist, .rightShoulder, .rightElbow, .rightWrist,
    ]
    /// Landmarks at or below this visibility are not drawn.
    private static let drawThreshold: Float = 0.1

    var body: some View {
        TimelineView(.animation) { _ in
            let landmarks = mode == .off ? nil : extraction.frame(at: playback.timeS)?.landmarks
            Canvas { context, size in
                guard let landmarks else { return }
                let arms = mode == .arms
                func point(_ landmark: PoseLandmark) -> CGPoint {
                    CGPoint(x: landmark.x * size.width, y: landmark.y * size.height)
                }

                var lines = Path()
                for (from, to) in arms ? Self.armConnections : Self.connections {
                    guard let a = landmarks[from], let b = landmarks[to],
                          a.visibility > Self.drawThreshold, b.visibility > Self.drawThreshold else { continue }
                    lines.move(to: point(a))
                    lines.addLine(to: point(b))
                }
                // Slim lines with a dark edge leave the swimmer visible against water and splash.
                context.stroke(lines, with: .color(.black.opacity(0.45)), style: StrokeStyle(lineWidth: arms ? 4 : 6, lineCap: .round))
                context.stroke(lines, with: .color(.white), style: StrokeStyle(lineWidth: arms ? 2 : 3, lineCap: .round))

                for name in LandmarkName.allCases {
                    guard let landmark = landmarks[name], landmark.visibility > Self.drawThreshold else { continue }
                    if arms, !Self.armPoints.contains(name) { continue }
                    let wristColor: Color? = name == .leftWrist ? .leftWrist : name == .rightWrist ? .rightWrist : nil
                    let radius: CGFloat = wristColor != nil ? 6 : (arms ? 2.5 : 4)
                    let center = point(landmark)
                    let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                    context.fill(dot, with: .color(wristColor ?? .white))
                    context.stroke(
                        dot,
                        with: .color(wristColor != nil ? .white : .black.opacity(0.45)),
                        lineWidth: wristColor != nil ? 2 : 1.5
                    )
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
