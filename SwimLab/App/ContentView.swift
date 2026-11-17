import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(SwimSession.self) private var session
    @AppStorage("hasSeenFilmingGuide") private var hasSeenFilmingGuide = false
    @State private var photoItem: PhotosPickerItem?
    @State private var isShowingPhotos = false
    @State private var isShowingFiles = false
    @State private var isShowingGuide = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header

                    if let message = session.errorMessage {
                        ErrorBanner(message: message)
                    }

                    if session.isTracking {
                        TrackingProgressPanel()
                    } else if let analysis = session.analysis, let strokes = session.strokes {
                        PlayerSection(analysis: analysis, strokes: strokes, viewportHeight: geometry.size.height)
                        if let rate = session.rate, rate.points.count >= 2 {
                            RateSection(analysis: analysis, strokes: strokes, rate: rate)
                        }
                        TrackingSection(analysis: analysis, strokes: strokes)
                    } else {
                        EmptyStatePanel(showGuide: { isShowingGuide = true })
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        // Content stops at the status bar instead of scrolling under the
        // clock; the page background still fills the screen.
        .clipped()
        .background(Color.bg.ignoresSafeArea())
        .photosPicker(isPresented: $isShowingPhotos, selection: $photoItem, matching: .videos, preferredItemEncoding: .current)
        .fileImporter(isPresented: $isShowingFiles, allowedContentTypes: [.movie, .video], allowsMultipleSelection: false) { result in
            importFile(result)
        }
        .onChange(of: photoItem) { _, item in
            importPhoto(item)
        }
        .sheet(isPresented: $isShowingGuide) {
            FilmingGuide { hasSeenFilmingGuide = true }
        }
        .onAppear {
            // The guide comes before the first import; afterwards it is one tap away.
            if !hasSeenFilmingGuide, !ProcessInfo.processInfo.arguments.contains("-SwimLabAutoRun") {
                isShowingGuide = true
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("SwimLab")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.text)
                    .accessibilityAddTraits(.isHeader)
                Text("Stroke counting from pose tracking")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Menu {
                    Button {
                        isShowingPhotos = true
                    } label: {
                        Label("Photo library", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        isShowingFiles = true
                    } label: {
                        Label("Files", systemImage: "folder")
                    }
                } label: {
                    Text("Choose video")
                }
                .buttonStyle(.control)
                .disabled(session.isTracking)

                Button("Analyze") { session.analyze() }
                    .buttonStyle(.primaryControl)
                    .disabled(!session.canAnalyze || session.isTracking)

                Spacer(minLength: 0)

                Button {
                    isShowingGuide = true
                } label: {
                    Image(systemName: "questionmark")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.iconControl)
                .accessibilityLabel("Filming guide")
            }

            if session.isLoadingVideo {
                Text("Loading video…")
                    .font(.footnote)
                    .foregroundStyle(Color.muted)
            } else if !session.fileName.isEmpty {
                Text(session.fileName)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityLabel("Chosen video: \(session.fileName)")
            }
        }
    }

    // MARK: - Import

    private func importPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        session.beginLoadingVideo()
        Task {
            do {
                guard let picked = try await item.loadTransferable(type: PickedVideo.self) else {
                    session.failLoadingVideo(named: nil)
                    return
                }
                // The Photos copy has a generated name; say where it came from instead.
                await session.setVideo(PickedVideo(url: picked.url, displayName: "Photo library video"))
            } catch {
                session.failLoadingVideo(named: nil)
            }
            photoItem = nil
        }
    }

    private func importFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure = result { session.failLoadingVideo(named: nil) }
            return
        }
        session.beginLoadingVideo()
        Task {
            do {
                let picked = try await Task.detached { try PickedVideo.copyToTemporaryStorage(from: url) }.value
                await session.setVideo(picked)
            } catch {
                session.failLoadingVideo(named: url.lastPathComponent)
            }
        }
    }
}

// MARK: - Supporting panels

private struct ErrorBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(Color.error)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.error.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.error.opacity(0.3), lineWidth: 1)
            }
            .accessibilityAddTraits(.isStaticText)
    }
}

private struct TrackingProgressPanel: View {
    @Environment(SwimSession.self) private var session

    var body: some View {
        let progress = session.progress
        Panel {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tracking pose")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.text)
                    Text(progress.total > 0 ? "Frame \(progress.done) of \(progress.total)" : "Preparing tracker…")
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer(minLength: 0)
                Button("Cancel") { session.cancelTracking() }
                    .buttonStyle(.control)
            }
            .padding(.bottom, 16)

            GeometryReader { bar in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.line)
                    Capsule()
                        .fill(Color.accent)
                        .frame(width: bar.size.width * (progress.total > 0 ? CGFloat(progress.done) / CGFloat(progress.total) : 0))
                }
            }
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel("Tracking progress")
            .accessibilityValue(progress.total > 0 ? "\(Int(100 * Double(progress.done) / Double(progress.total))) percent" : "Starting")

            Text("Keep SwimLab open while it tracks. Leaving the app pauses it.")
                .font(.footnote)
                .foregroundStyle(Color.secondaryText)
                .padding(.top, 16)
        }
    }
}

private struct EmptyStatePanel: View {
    let showGuide: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "video")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color.muted)
                .accessibilityHidden(true)
            Text("Choose a side-view swim clip")
                .font(.headline.weight(.medium))
                .foregroundStyle(Color.text)
                .padding(.top, 4)
            Text("Pose tracking runs on your iPhone. A steady side view from deck level, with the swimmer large in frame, counts best.")
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
                .multilineTextAlignment(.center)
            Button("How to film a clip", action: showGuide)
                .buttonStyle(.control)
                .padding(.top, 4)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 48)
        .frame(maxWidth: .infinity)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Radius.panel))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.panel)
                .strokeBorder(Color.controlLine, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
    }
}
