import AnalysisEngine
import AVFoundation
import Foundation
import Observation
import UIKit

/// The clip library on disk: one folder per clip in Application Support,
/// holding plain files that are easy to look at, test and migrate.
///
///     Clips/<id>/video.<ext>       the swimmer's video, moved in from the import
///     Clips/<id>/landmarks.json    the tracked pose, in the export format
///     Clips/<id>/edits.json        the correction history
///     Clips/<id>/meta.json         name, dates, engine version, saved figures
///     Clips/<id>/thumbnail.jpg     a still for the list
///
/// Results are never stored: a reopened clip runs the engine again on its
/// landmarks and edits, which takes milliseconds and keeps one source of truth.
@MainActor
@Observable
final class ClipStore {
    /// Bumped whenever the engine's counting changes, so a saved clip can say
    /// it was recounted. Recorded with each save.
    static let engineVersion = 2

    struct Meta: Codable, Identifiable, Equatable {
        let id: UUID
        var name: String
        let createdAt: Date
        var updatedAt: Date
        var engineVersion: Int
        /// The count and rate when last saved, for the list and to notice a
        /// recount.
        var savedCount: Int
        var averageRateSpm: Double?
        var review: SwimSession.ReviewStatus
        let durationS: Double
        let videoFile: String
    }

    /// Newest first.
    private(set) var clips: [Meta] = []
    let root: URL

    nonisolated static var defaultRoot: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Clips", isDirectory: true)
    }

    init(root: URL = ClipStore.defaultRoot) {
        self.root = root
        reload()
    }

    // MARK: - Reading

    func reload() {
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        clips = folders
            .compactMap { try? Self.decode(Meta.self, from: $0.appendingPathComponent("meta.json")) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func videoURL(for meta: Meta) -> URL {
        folder(for: meta.id).appendingPathComponent(meta.videoFile)
    }

    func thumbnailURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("thumbnail.jpg")
    }

    /// Space the clip takes on this iPhone, almost all of it the video.
    func diskSize(of id: UUID) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(for: id), includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    struct Loaded {
        let meta: Meta
        let extraction: PoseExtractionResult
        let history: [Correction]
        /// The corrections file made no sense and was set aside, not overwritten.
        let historyWasUnreadable: Bool
        let videoURL: URL
    }

    func load(_ id: UUID) throws -> Loaded {
        let folder = folder(for: id)
        let meta = try Self.decode(Meta.self, from: folder.appendingPathComponent("meta.json"))
        let payload = try Self.decode(LandmarkJSONExporter.Payload.self, from: folder.appendingPathComponent("landmarks.json"))
        let edits = folder.appendingPathComponent("edits.json")
        var history: [Correction] = []
        var historyWasUnreadable = false
        if FileManager.default.fileExists(atPath: edits.path) {
            do {
                history = try Self.decode([Correction].self, from: edits)
            } catch is DecodingError {
                // The next save would write over it.
                let kept = folder.appendingPathComponent("edits-unreadable-\(UUID().uuidString).json")
                try FileManager.default.moveItem(at: edits, to: kept)
                historyWasUnreadable = true
            }
        }
        let extraction = PoseExtractionResult(
            videoName: payload.video,
            fps: payload.fps,
            width: payload.width,
            height: payload.height,
            durationS: meta.durationS,
            frames: payload.frames
        )
        return Loaded(meta: meta, extraction: extraction, history: history, historyWasUnreadable: historyWasUnreadable, videoURL: videoURL(for: meta))
    }

    // MARK: - Writing

    /// Saves a newly tracked clip, moving the video copy into the clip's
    /// folder. Nothing is left half-saved: on failure the folder is removed
    /// and the video stays where it was.
    func create(videoAt source: URL, name: String, extraction: PoseExtractionResult) throws -> Meta {
        let id = UUID()
        let folder = folder(for: id)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let videoFile = "video." + (source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased())
        let now = Self.now
        let meta = Meta(
            id: id,
            name: name,
            createdAt: now,
            updatedAt: now,
            engineVersion: Self.engineVersion,
            savedCount: 0,
            averageRateSpm: nil,
            review: .none,
            durationS: extraction.durationS,
            videoFile: videoFile
        )
        do {
            try LandmarkJSONExporter.data(for: extraction).write(to: folder.appendingPathComponent("landmarks.json"), options: .atomic)
            try Self.encode([Correction](), to: folder.appendingPathComponent("edits.json"))
            try Self.encode(meta, to: folder.appendingPathComponent("meta.json"))
            try manager.moveItem(at: source, to: folder.appendingPathComponent(videoFile))
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        clips.insert(meta, at: 0)
        makeThumbnail(for: meta)
        return meta
    }

    /// Track again on a saved clip: new landmarks, and the old corrections
    /// go, as they belonged to the old tracking.
    func replaceLandmarks(of id: UUID, with extraction: PoseExtractionResult) throws {
        let folder = folder(for: id)
        try LandmarkJSONExporter.data(for: extraction).write(to: folder.appendingPathComponent("landmarks.json"), options: .atomic)
        try Self.encode([Correction](), to: folder.appendingPathComponent("edits.json"))
        try update(id) { $0.engineVersion = Self.engineVersion }
    }

    /// Writes the correction history and the figures the list shows.
    func saveEdits(of id: UUID, history: [Correction], count: Int, averageRateSpm: Double?, review: SwimSession.ReviewStatus) throws {
        try Self.encode(history, to: folder(for: id).appendingPathComponent("edits.json"))
        try update(id) { meta in
            meta.savedCount = count
            meta.averageRateSpm = averageRateSpm
            meta.review = review
            meta.engineVersion = Self.engineVersion
        }
    }

    func rename(_ id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try update(id) { $0.name = trimmed }
    }

    func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: folder(for: id))
        clips.removeAll { $0.id == id }
    }

    private func update(_ id: UUID, _ change: (inout Meta) -> Void) throws {
        let url = folder(for: id).appendingPathComponent("meta.json")
        var meta = try Self.decode(Meta.self, from: url)
        change(&meta)
        meta.updatedAt = Self.now
        try Self.encode(meta, to: url)
        if let index = clips.firstIndex(where: { $0.id == id }) {
            clips[index] = meta
        }
    }

    /// A still from a second in, or the first frame of a shorter clip.
    private func makeThumbnail(for meta: Meta) {
        let video = videoURL(for: meta)
        let target = thumbnailURL(for: meta.id)
        Task.detached(priority: .utility) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 320, height: 320)
            let time = CMTime(seconds: min(1, meta.durationS / 2), preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image,
                  let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.7) else { return }
            try? data.write(to: target, options: .atomic)
            await MainActor.run { [weak self] in self?.thumbnailsChanged += 1 }
        }
    }

    /// Bumped when a thumbnail lands, so the list redraws.
    private(set) var thumbnailsChanged = 0

    // MARK: - Files

    /// Whole milliseconds, as the files store dates, so a clip reads back
    /// equal and clips saved in the same second keep their order.
    private static var now: Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded(.down) / 1000)
    }

    nonisolated(unsafe) private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func encode<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(dateFormatter.string(from: date))
        }
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = dateFormatter.date(from: text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
            }
            return date
        }
        return try decoder.decode(type, from: Data(contentsOf: url))
    }
}
