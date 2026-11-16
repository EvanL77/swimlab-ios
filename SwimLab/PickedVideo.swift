import Foundation
import CoreTransferable
import PhotosUI
import UniformTypeIdentifiers

struct PickedVideo: Transferable {
    let url: URL

    static func copyToTemporaryStorage(from sourceURL: URL) throws -> PickedVideo {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let copyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension)
        try FileManager.default.copyItem(at: sourceURL, to: copyURL)
        return PickedVideo(url: copyURL)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            try copyToTemporaryStorage(from: received.file)
        }
    }
}
