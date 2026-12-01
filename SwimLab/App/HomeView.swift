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
    @State private var importToken = UUID()
    @State private var isShowingPhotos = false
    @State private var isShowingFiles = false
    @State private var renaming: ClipStore.Meta?
    @State private var newName = ""
    @State private var deleting: ClipStore.Meta?
    @State private var libraryError: String?

    private var clips: [ClipStore.Meta] { session.store?.clips ?? [] }

    var body: some View {
        List {
            if let message = session.errorMessage ?? libraryError {
                Section {
                    ErrorBanner(message: message)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                start
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            // A result that could not be saved is still one tap away.
            if session.clipScreen == .result, session.clipID == nil, let strokes = session.strokes {
                Section {
                    LastClipRow(name: session.fileName, strokes: strokes, open: openClip)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if !clips.isEmpty {
                Section {
                    ForEach(clips) { meta in
                        Button {
                            session.open(meta.id)
                            openClip()
                        } label: {
                            ClipRow(meta: meta)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.panel)
                        .swipeActions(edge: .trailing) {
                            // Red, not the app's aqua tint.
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = meta }
                                .tint(Color.error)
                            Button("Rename", systemImage: "pencil") { startRenaming(meta) }
                                .tint(Color.control)
                        }
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { startRenaming(meta) }
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = meta }
                        }
                    }
                } header: {
                    Text("Clips")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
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
        .alert("Rename clip", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") { finishRenaming() }
        }
        .confirmationDialog(
            deleting.map { "Delete “\($0.name)”?" } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete clip", role: .destructive) { finishDeleting() }
        } message: {
            Text("The video, its tracking and your corrections are removed from SwimLab. The original in Photos or Files is not touched.")
        }
    }

    private func startRenaming(_ meta: ClipStore.Meta) {
        newName = meta.name
        renaming = meta
    }

    private func finishRenaming() {
        guard let meta = renaming, let store = session.store else { return }
        renaming = nil
        if session.clipID == meta.id {
            session.rename(to: newName)
        } else {
            do { try store.rename(meta.id, to: newName) } catch { libraryError = "Couldn't rename “\(meta.name)”. \(error.localizedDescription)" }
        }
    }

    private func finishDeleting() {
        guard let meta = deleting else { return }
        deleting = nil
        do {
            try session.deleteClip(meta.id)
            libraryError = nil
        } catch {
            libraryError = "Couldn't delete “\(meta.name)”. \(error.localizedDescription)"
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 16) {
            // The introduction is for a first visit; with clips saved, the
            // buttons are enough.
            if clips.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Count strokes from a swim clip")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.text)
                    Text("Choose a side-view video of one swimmer. Pose tracking runs on this iPhone, and nothing is uploaded.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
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

            if clips.isEmpty {
                Button("How to film a clip", action: showGuide)
                    .font(.subheadline)
            }
        }
    }

    // MARK: - Import

    private func importPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        let token = UUID()
        importToken = token
        session.beginLoadingVideo()
        openClip()
        Task {
            defer { if importToken == token { photoItem = nil } }
            do {
                guard let picked = try await item.loadTransferable(type: PickedVideo.self) else {
                    if importToken == token { session.failLoadingVideo(named: nil) }
                    return
                }
                guard importToken == token else {
                    picked.deleteCopy()
                    return
                }
                // The Photos copy has a generated name; say where it came from instead.
                await session.setVideo(PickedVideo(url: picked.url, displayName: "Photo library video"))
            } catch {
                if importToken == token { session.failLoadingVideo(named: nil) }
            }
        }
    }

    private func importFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure = result { session.failLoadingVideo(named: nil) }
            return
        }
        let token = UUID()
        importToken = token
        session.beginLoadingVideo()
        openClip()
        Task {
            do {
                let picked = try await Task.detached { try PickedVideo.copyToTemporaryStorage(from: url) }.value
                guard importToken == token else {
                    picked.deleteCopy()
                    return
                }
                await session.setVideo(picked)
            } catch {
                if importToken == token { session.failLoadingVideo(named: url.lastPathComponent) }
            }
        }
    }
}

/// A result that could not be saved to the library, kept one tap from Home
/// so a back swipe does not lose it.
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

/// One saved clip in the library: a still, the name, when it was filmed in,
/// and its count, rate and review state.
private struct ClipRow: View {
    @Environment(SwimSession.self) private var session
    let meta: ClipStore.Meta

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 3) {
                Text(meta.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(figures)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(meta.createdAt, format: .dateTime.day().month(.abbreviated))
                        .foregroundStyle(Color.muted)
                    if let size {
                        Text("· \(size)").foregroundStyle(Color.muted)
                    }
                    review
                }
                .font(.footnote)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the clip")
    }

    /// Saved clips keep a full copy of the video, so their size is shown.
    private var size: String? {
        guard let bytes = session.store?.diskSize(of: meta.id), bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var figures: String {
        var parts = ["\(meta.savedCount) \(meta.savedCount == 1 ? "stroke" : "strokes")"]
        if let rate = meta.averageRateSpm, rate > 0 { parts.append("\(Format.fixed(rate, 0)) /min") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var review: some View {
        switch meta.review {
        case .none:
            EmptyView()
        case .open(let count):
            Text("· \(count) to check").foregroundStyle(Color.warn)
        case .reviewed:
            Text("· Reviewed").foregroundStyle(Color.secondaryText)
        }
    }

    private var thumbnail: some View {
        // Read so the row redraws when a thumbnail is written.
        let _ = session.store?.thumbnailsChanged
        let image = session.store.flatMap { UIImage(contentsOfFile: $0.thumbnailURL(for: meta.id).path) }
        return ZStack {
            Color.black
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "figure.pool.swim")
                    .foregroundStyle(Color.muted)
            }
        }
        .frame(width: 72, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}
