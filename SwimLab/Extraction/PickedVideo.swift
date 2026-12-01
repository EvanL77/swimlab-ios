import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A video the swimmer chose, copied into temporary storage so it stays
/// readable after the picker goes away. The copy is deleted when another
/// video replaces it, and any left behind are cleared at the next launch.
struct PickedVideo: Transferable, Equatable {
    let url: URL
    /// The name to show and export; the copy itself has a generated name.
    let displayName: String

    static let copyFolderName = "SwimLabVideos"

    static var copyFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(copyFolderName, isDirectory: true)
    }

    static func copyToTemporaryStorage(from sourceURL: URL) throws -> PickedVideo {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing { sourceURL.stopAccessingSecurityScopedResource() }
        }
        try FileManager.default.createDirectory(at: copyFolder, withIntermediateDirectories: true)
        let copyURL = copyFolder
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension)
        try FileManager.default.copyItem(at: sourceURL, to: copyURL)
        return PickedVideo(url: copyURL, displayName: sourceURL.lastPathComponent)
    }

    /// Deletes the temporary copy. A video already moved into the clip
    /// library is not a copy and is left alone.
    func deleteCopy() {
        guard url.standardizedFileURL.deletingLastPathComponent() == Self.copyFolder.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes video copies and exports left by an earlier run.
    static func clearLeftovers() {
        let manager = FileManager.default
        try? manager.removeItem(at: copyFolder)
        let temporary = manager.temporaryDirectory
        for name in (try? manager.contentsOfDirectory(atPath: temporary.path)) ?? []
        where name.hasPrefix(LandmarkJSONExporter.exportFolderPrefix) {
            try? manager.removeItem(at: temporary.appendingPathComponent(name))
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            try copyToTemporaryStorage(from: received.file)
        }
    }
}
