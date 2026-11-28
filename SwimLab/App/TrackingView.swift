import AVFoundation
import SwiftUI

/// Between choosing a video and its result: loading, tracking with progress
/// and Cancel, or the reason tracking failed with Try again. The clip's first
/// frame stays on screen throughout, so it is clear which video this is.
struct TrackingView: View {
    @Environment(SwimSession.self) private var session
    @State private var poster: UIImage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                posterView

                switch session.clipScreen {
                case .failed:
                    failed
                case .tracking:
                    tracking
                default:
                    loading
                }
            }
            .padding(.bottom, 48)
        }
        .background(Color.bg.ignoresSafeArea())
        .navigationTitle(session.fileName.isEmpty ? "New clip" : session.fileName)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(session.clipScreen != .failed)
        .task(id: session.video?.url) { await loadPoster() }
    }

    private var posterView: some View {
        Color.black
            .aspectRatio(posterAspect, contentMode: .fit)
            .overlay {
                if let poster {
                    Image(uiImage: poster)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .opacity(session.clipScreen == .failed ? 0.4 : 0.7)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 320)
            .accessibilityHidden(true)
    }

    private var posterAspect: CGFloat {
        guard let poster, poster.size.height > 0 else { return 16 / 9 }
        return poster.size.width / poster.size.height
    }

    private var loading: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text("Loading video…")
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
        }
        .padding(.horizontal, 16)
    }

    private var tracking: some View {
        let progress = session.progress
        let fraction = progress.total > 0 ? Double(progress.done) / Double(progress.total) : 0
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tracking pose")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.text)
                Text(progress.total > 0 ? "Frame \(progress.done) of \(progress.total)" : "Preparing tracker…")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
            }

            ProgressView(value: fraction)
                .tint(Color.accent)
                .accessibilityLabel("Tracking progress")
                .accessibilityValue(progress.total > 0 ? "\(Int(100 * fraction)) percent" : "Starting")

            Text("Keep SwimLab open while it tracks. Leaving the app pauses it.")
                .font(.footnote)
                .foregroundStyle(Color.secondaryText)

            Button("Cancel", role: .cancel) { session.cancelTracking() }
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
        .padding(.horizontal, 16)
    }

    private var failed: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tracking failed")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.text)
                Text(session.trackingError ?? "")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Button("Try again") { session.analyze() }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color.onAccent)
                Button("Choose another") { session.dismissTrackingError() }
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 16)
    }

    private func loadPoster() async {
        guard let url = session.video?.url else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1200, height: 1200)
        if let image = try? await generator.image(at: .zero).image {
            poster = UIImage(cgImage: image)
        }
    }
}
