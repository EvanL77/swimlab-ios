import Foundation

struct LandmarkJSONExporter {
    struct Payload: Codable {
        let video: String
        let fps: Double
        let width: Int
        let height: Int
        let model: String
        let frames: [LandmarkFrame]
    }

    static func write(result: PoseExtractionResult) throws -> URL {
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
        let data = try encoder.encode(payload)

        let timestampFormatter = DateFormatter()
        timestampFormatter.locale = Locale(identifier: "en_US_POSIX")
        timestampFormatter.timeZone = .current
        timestampFormatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let timestamp = timestampFormatter.string(from: Date())
        let uniqueSuffix = UUID().uuidString.prefix(8).lowercased()
        let fileName = "landmarks-\(timestamp)-\(uniqueSuffix).json"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }
}
