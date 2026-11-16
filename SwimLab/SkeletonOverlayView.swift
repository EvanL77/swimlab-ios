import SwiftUI

struct SkeletonOverlayView: View {
    let frame: LandmarkFrame?
    let videoSize: CGSize

    private let connections: [(LandmarkName, LandmarkName)] = [
        (.leftShoulder, .rightShoulder),
        (.leftShoulder, .leftElbow),
        (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow),
        (.rightElbow, .rightWrist),
        (.leftShoulder, .leftHip),
        (.rightShoulder, .rightHip),
        (.leftHip, .rightHip)
    ]

    /// Below this a landmark is not drawn at all. Matches the threshold the
    /// analysis pipeline trusts (`visionConfidenceThreshold`), so the overlay
    /// shows what the engine actually uses.
    ///
    /// It used to draw everything above 0.1, which is why markers appeared
    /// "off the swimmer": on `ben.MOV`, 16% of drawn landmarks sat in the
    /// 0.1–0.5 band — positions the engine discards, rendered as confidently
    /// as good ones. Landmarks between `ghostThreshold` and this are still
    /// shown, but faded, so a weak track reads as weak instead of wrong.
    private let drawThreshold: Float = visionConfidenceThreshold
    private let ghostThreshold: Float = 0.25

    var body: some View {
        Canvas { context, size in
            guard let landmarks = frame?.landmarks else { return }
            let rect = aspectFitRect(videoSize: videoSize, containerSize: size)

            func entry(_ name: LandmarkName) -> (point: CGPoint, confident: Bool)? {
                guard let landmark = landmarks[name], landmark.visibility > ghostThreshold else { return nil }
                let point = CGPoint(
                    x: rect.minX + landmark.x * rect.width,
                    y: rect.minY + landmark.y * rect.height
                )
                return (point, landmark.visibility > drawThreshold)
            }

            var confidentPath = Path()
            var ghostPath = Path()
            for (start, end) in connections {
                guard let a = entry(start), let b = entry(end) else { continue }
                if a.confident && b.confident {
                    confidentPath.move(to: a.point)
                    confidentPath.addLine(to: b.point)
                } else {
                    ghostPath.move(to: a.point)
                    ghostPath.addLine(to: b.point)
                }
            }
            context.stroke(ghostPath, with: .color(.green.opacity(0.25)), lineWidth: 2)
            context.stroke(confidentPath, with: .color(.green), lineWidth: 3)

            for name in LandmarkName.allCases {
                guard let e = entry(name) else { continue }
                let isWrist = name == .leftWrist || name == .rightWrist
                let radius: CGFloat = isWrist ? 5 : 4
                let base: Color = isWrist ? .red : .cyan
                let color = e.confident ? base : base.opacity(0.3)
                let dot = CGRect(x: e.point.x - radius, y: e.point.y - radius,
                                 width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: dot), with: .color(color))
            }
        }
    }

    private func aspectFitRect(videoSize: CGSize, containerSize: CGSize) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }

        let scale = min(containerSize.width / videoSize.width, containerSize.height / videoSize.height)
        let fittedSize = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(
            x: (containerSize.width - fittedSize.width) / 2,
            y: (containerSize.height - fittedSize.height) / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }
}
