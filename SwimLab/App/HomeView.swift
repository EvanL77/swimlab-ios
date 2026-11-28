import AnalysisEngine
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The app's navigation: Home, and one screen past it for the clip being
/// loaded, tracked or shown. Which of those it is follows the session, so a
/// cancelled run or an unreadable file falls back to Home on its own.
struct RootView: View {
    @Environment(SwimSession.self) private var session
    @AppStorage("hasSeenFilmingGuide") private var hasSeenFilmingGuide = false
    @State private var isShowingClip = false
    @State private var isShowingGuide = false

    var body: some View {
        NavigationStack {
            HomeView(openClip: { isShowingClip = true }, showGuide: { isShowingGuide = true })
                .navigationDestination(isPresented: clipBinding) {
                    ClipView()
                }
        }
        .sheet(isPresented: $isShowingGuide) {
            FilmingGuide { hasSeenFilmingGuide = true }
        }
        .onChange(of: session.clipScreen) { _, screen in
            if screen == nil { isShowingClip = false }
        }
        .onAppear {
            // The guide comes before the first import; afterwards it is one tap away.
            if !hasSeenFilmingGuide, !ProcessInfo.processInfo.arguments.contains("-SwimLabAutoRun") {
                isShowingGuide = true
            }
            #if DEBUG
            // The debug auto-run loads a clip without the picker; show it.
            if ProcessInfo.processInfo.arguments.contains("-SwimLabAutoRun") { isShowingClip = true }
            #endif
        }
    }

    private var clipBinding: Binding<Bool> {
        Binding(
            get: { isShowingClip && session.clipScreen != nil },
            set: { showing in
                isShowingClip = showing
                if !showing, session.clipScreen == .failed { session.dismissTrackingError() }
            }
        )
    }
}

/// The clip screen swaps in place as the session moves from loading to
/// tracking to the result, so tracking is not a page to go back to.
struct ClipView: View {
    @Environment(SwimSession.self) private var session

    var body: some View {
        switch session.clipScreen {
        case .result:
            ResultView()
        case .loading, .tracking, .failed, nil:
            TrackingView()
        }
    }
}

struct HomeView: View {
    @Environment(SwimSession.self) private var session
    let openClip: () -> Void
    let showGuide: () -> Void

    @State private var photoItem: PhotosPickerItem?
    @State private var isShowingPhotos = false
    @State private var isShowingFiles = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let message = session.errorMessage {
                    ErrorBanner(message: message)
                }

                if session.clipScreen == .result, let strokes = session.strokes {
                    LastClipRow(name: session.fileName, strokes: strokes, open: openClip)
                }

                start
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 48)
        }
        .background(Color.bg.ignoresSafeArea())
        .navigationTitle("SwimLab")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: showGuide) {
                    Image(systemName: "questionmark.circle")
                }
                .accessibilityLabel("How to film a clip")
            }
        }
        .photosPicker(isPresented: $isShowingPhotos, selection: $photoItem, matching: .videos, preferredItemEncoding: .current)
        .fileImporter(isPresented: $isShowingFiles, allowedContentTypes: [.movie, .video], allowsMultipleSelection: false) { result in
            importFile(result)
        }
        .onChange(of: photoItem) { _, item in
            importPhoto(item)
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Count strokes from a swim clip")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.text)
                Text("Choose a side-view video of one swimmer. Pose tracking runs on this iPhone, and nothing is uploaded.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 12) {
                Button {
                    isShowingPhotos = true
                } label: {
                    Label("Choose swim video", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.onAccent)

                Button {
                    isShowingFiles = true
                } label: {
                    Label("Choose from Files", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)

            Button("How to film a clip", action: showGuide)
                .font(.subheadline)
        }
    }

    // MARK: - Import

    private func importPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        session.beginLoadingVideo()
        openClip()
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
        openClip()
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

/// The result still held from the last run, one tap from Home. Until the clip
/// library exists, this is what keeps a back swipe from losing the analysis.
private struct LastClipRow: View {
    let name: String
    let strokes: StrokeSet
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "figure.pool.swim")
                    .font(.title3)
                    .foregroundStyle(Color.accent)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(summary)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Radius.panel))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Last clip, \(name), \(summary)")
    }

    private var summary: String {
        var parts = ["\(strokes.strokeCount) \(strokes.strokeCount == 1 ? "stroke" : "strokes")"]
        if let rate = strokes.rateSpm, rate > 0 { parts.append("\(Format.fixed(rate, 0)) /min") }
        return parts.joined(separator: " · ")
    }
}

struct ErrorBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(Color.error)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.error.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
            .accessibilityAddTraits(.isStaticText)
    }
}
