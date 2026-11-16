import AVKit
import AnalysisEngine
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var selectedItem: PhotosPickerItem?
    @State private var selectedVideo: PickedVideo?
    @State private var isShowingFileImporter = false
    @State private var result: PoseExtractionResult?
    @State private var analysisResult: StrokeAnalysisResult?
    @State private var player: AVPlayer?
    @State private var currentTime: TimeInterval = 0
    @State private var timeObserver: Any?
    @State private var isProcessing = false
    @State private var processedFrames = 0
    @State private var totalFrames = 0
    @State private var errorMessage: String?
    @State private var exportURL: URL?
    @State private var extractionTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    pickerSection

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.callout)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if isProcessing {
                        processingSection
                    }

                    if let result, let player {
                        playbackSection(result: result, player: player)
                        if let analysisResult {
                            metricsSection(result: analysisResult)
                        }
                        qualitySection(report: result.qualityReport)
                        exportSection
                    } else {
                        emptySection
                    }
                }
                .padding()
            }
            .navigationTitle("SwimLab AI")
            .onChange(of: selectedItem) { _, newItem in
                loadSelectedVideo(from: newItem)
            }
            .fileImporter(
                isPresented: $isShowingFileImporter,
                allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie],
                allowsMultipleSelection: false
            ) { result in
                loadImportedFile(result)
            }
            .onDisappear {
                removeTimeObserver()
                extractionTask?.cancel()
            }
        }
    }

    private var pickerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Stroke Count Prototype")
                .font(.title2.bold())

            HStack {
                PhotosPicker(
                    selection: $selectedItem,
                    matching: .videos,
                    preferredItemEncoding: .current
                ) {
                    Label("Photos", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isProcessing)

                Button {
                    isShowingFileImporter = true
                } label: {
                    Label("Files", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isProcessing)
            }

            if let selectedVideo {
                HStack {
                    Image(systemName: "film")
                    Text(selectedVideo.url.lastPathComponent)
                        .lineLimit(1)
                    Spacer()
                    Button("Analyze Video") {
                        runExtraction(for: selectedVideo)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isProcessing)
                }
                .font(.callout)
            }
        }
    }

    private var processingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView(value: totalFrames == 0 ? nil : Double(processedFrames),
                         total: Double(max(totalFrames, 1))) {
                Text("Analyzing video")
            } currentValueLabel: {
                Text("\(processedFrames) / \(max(totalFrames, 1)) frames")
                    .monospacedDigit()
            }

            Button(role: .cancel) {
                extractionTask?.cancel()
            } label: {
                Label("Cancel", systemImage: "xmark.circle")
            }
            .buttonStyle(.bordered)
        }
    }

    private func playbackSection(result: PoseExtractionResult, player: AVPlayer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Skeleton Overlay")
                .font(.headline)

            ZStack {
                VideoPlayer(player: player)

                SkeletonOverlayView(
                    frame: result.displayFrame(at: currentTime),
                    videoSize: CGSize(width: result.width, height: result.height)
                )
                .allowsHitTesting(false)
            }
            .aspectRatio(CGFloat(result.width) / CGFloat(result.height), contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack {
                Button {
                    player.seek(to: .zero)
                    player.play()
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(.bordered)

                Button {
                    player.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
                .buttonStyle(.bordered)

                Spacer()

                Text(String(format: "%.2fs", currentTime))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func qualitySection(report: TrackingQualityReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tracking Quality")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text("Pose detected")
                    Text("\(report.poseDetectedPercent, specifier: "%.0f")%")
                        .monospacedDigit()
                }
                GridRow {
                    Text("Left wrist tracked")
                    Text("\(report.leftWrist.trackedPercent, specifier: "%.0f")%")
                        .monospacedDigit()
                }
                GridRow {
                    Text("Right wrist tracked")
                    Text("\(report.rightWrist.trackedPercent, specifier: "%.0f")%")
                        .monospacedDigit()
                }
                GridRow {
                    Text("Longest left gap")
                    Text("\(report.leftWrist.longestGapSeconds, specifier: "%.2f")s")
                        .monospacedDigit()
                }
                GridRow {
                    Text("Longest right gap")
                    Text("\(report.rightWrist.longestGapSeconds, specifier: "%.2f")s")
                        .monospacedDigit()
                }
            }
            .font(.callout)

            Text("Pose detected is a share of all frames. Wrist tracked is a "
                 + "share of frames where a pose was found, matching the "
                 + "Phase 0 gate. Measured over the whole clip, not a detected "
                 + "active-swim window.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    private func metricsSection(result: StrokeAnalysisResult) -> some View {
        let strokesPerMinute = result.metrics.strokesPerMinute.map {
            String(format: "%.1f", $0)
        } ?? "—"
        let secondsPerStroke = result.metrics.secondsPerStroke.map {
            String(format: "%.2f", $0)
        } ?? "—"
        let strokesPerSecond = result.metrics.strokesPerSecond.map {
            String(format: "%.2f", $0)
        } ?? "—"
        let activeStart = Double(result.activeWindowStartMS) / 1_000.0
        let activeEnd = Double(result.activeWindowEndMS) / 1_000.0
        let activeStartText = String(format: "%.1f", activeStart)
        let activeEndText = String(format: "%.1f", activeEnd)

        return VStack(alignment: .leading, spacing: 12) {
            Text("Stroke Metrics")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    Text("Stroke count")
                    Text("\(result.metrics.strokeCount)")
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                GridRow {
                    Text("Cycles")
                    Text(
                        result.metrics.cycleCount.formatted(
                            .number.precision(.fractionLength(0...1))
                        )
                    )
                    .monospacedDigit()
                }
                GridRow {
                    Text("Strokes / minute")
                    Text(strokesPerMinute)
                        .monospacedDigit()
                }
                GridRow {
                    Text("Seconds / stroke")
                    Text(secondsPerStroke)
                        .monospacedDigit()
                }
                GridRow {
                    Text("Strokes / second")
                    Text(strokesPerSecond)
                        .monospacedDigit()
                }
            }
            .font(.callout)

            Text("Active swim: \(activeStartText)–\(activeEndText) seconds")
            .font(.caption)
            .foregroundStyle(.secondary)

            if result.cycleRegime {
                Text(
                    "One arm had the clearest repeating signal, so each detected "
                        + "full arm cycle contributes two strokes."
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            } else if result.metrics.strokesPerMinute == nil {
                Text("At least three detected events are needed to estimate rate.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var exportSection: some View {
        if let exportURL {
            ShareLink(item: exportURL) {
                Label("Export landmarks.json", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private var emptySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose a side-view swim clip to count freestyle strokes.")
                .font(.body)
            Text("MediaPipe tracks the swimmer; the app derives count and rate from wrist motion.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    private func loadSelectedVideo(from item: PhotosPickerItem?) {
        guard let item else { return }
        extractionTask?.cancel()
        errorMessage = nil
        result = nil
        analysisResult = nil
        exportURL = nil
        currentTime = 0
        removeTimeObserver()
        player = nil

        extractionTask = Task {
            do {
                let picked = try await item.loadTransferable(type: PickedVideo.self)
                await MainActor.run {
                    selectedVideo = picked
                }
            } catch {
                await MainActor.run {
                    errorMessage = "Could not load selected video: \(error.localizedDescription)"
                }
            }
        }
    }

    private func loadImportedFile(_ fileResult: Result<[URL], Error>) {
        extractionTask?.cancel()
        errorMessage = nil
        result = nil
        analysisResult = nil
        exportURL = nil
        currentTime = 0
        removeTimeObserver()
        player = nil

        do {
            guard let url = try fileResult.get().first else { return }
            selectedVideo = try PickedVideo.copyToTemporaryStorage(from: url)
        } catch {
            errorMessage = "Could not import selected file: \(error.localizedDescription)"
        }
    }

    private func runExtraction(for video: PickedVideo) {
        extractionTask?.cancel()
        errorMessage = nil
        result = nil
        analysisResult = nil
        exportURL = nil
        currentTime = 0
        processedFrames = 0
        totalFrames = 0
        isProcessing = true

        extractionTask = Task {
            do {
                let extractor = MediaPipePoseExtractor()
                let extracted = try await extractor.extract(from: video.url) { processed, total in
                    Task { @MainActor in
                        processedFrames = processed
                        totalFrames = total
                    }
                }
                try Task.checkCancellation()

                let analysisOutcome: (result: StrokeAnalysisResult?, error: String?)
                let analysisFrames = extracted.frames
                let analysisFPS = extracted.fps
                let analysisTask = Task.detached(priority: .userInitiated) {
                    try StrokeAnalysisEngine().analyze(
                        frames: analysisFrames,
                        fps: analysisFPS
                    )
                }
                do {
                    let analysis = try await withTaskCancellationHandler {
                        try await analysisTask.value
                    } onCancel: {
                        analysisTask.cancel()
                    }
                    analysisOutcome = (analysis, nil)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    analysisOutcome = (nil, error.localizedDescription)
                }
                try Task.checkCancellation()

                let url = try LandmarkJSONExporter.write(result: extracted)

                await MainActor.run {
                    result = extracted
                    analysisResult = analysisOutcome.result
                    if let analysisError = analysisOutcome.error {
                        errorMessage = "Stroke analysis failed: \(analysisError)"
                    }
                    exportURL = url
                    configurePlayer(with: video.url)
                    isProcessing = false
                }
            } catch is CancellationError {
                await MainActor.run {
                    isProcessing = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = "Processing failed: \(error.localizedDescription)"
                    isProcessing = false
                }
            }
        }
    }

    private func configurePlayer(with url: URL) {
        removeTimeObserver()
        currentTime = 0
        let newPlayer = AVPlayer(url: url)
        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            currentTime = time.seconds
        }
        player = newPlayer
    }

    private func removeTimeObserver() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
    }
}
