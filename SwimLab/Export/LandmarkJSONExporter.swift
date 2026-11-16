import Foundation

/// Writes `landmarks.json` in the schema the web app exports and
/// `test/evaluate.mjs` reads: video, fps, width, height, model, and frames of
/// `{ t_ms, landmarks }` with `landmarks` null where no pose was found.
enum LandmarkJSONExporter {
    struct Payload: Codable {
        let video: String
        let fps: Double
        let width: Int
        let height: Int
        let model: String
        let frames: [LandmarkFrame]
    }

    static let exportFolderPrefix = "SwimLabExport-"

    static func data(for result: PoseExtractionResult) throws -> Data {
        let payload = Payload(
            video: result.videoName,
            fps: result.fps,
            width: result.width,
            height: result.height,
            model: "MediaPipe-iOS",
            frames: result.frames
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    /// The file is always called `landmarks.json`, as the web download is, so
    /// each export gets its own temporary folder.
    static func write(result: PoseExtractionResult) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(exportFolderPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("landmarks.json")
        try data(for: result).write(to: url, options: .atomic)
        return url
    }
}
