#if DEBUG
import CoreVideo
import Foundation
import MediaPipeTasksVision

/// Debug-only: runs MediaPipe on one still, with no video and no temporal
/// state, to separate "the two apps see different pixels" from "MediaPipe
/// itself answers differently on iOS and on the web".
///
///     xcrun simctl launch booted LyonsLLC.SwimLabAI \
///         -SwimLabProbeImage frame.rgba -SwimLabProbeWidth 480 -SwimLabProbeHeight 854
///
/// `frame.rgba` is raw 8-bit RGBA in the app's Documents folder: the exact
/// pixels a browser canvas held for a frame. The landmarks land in
/// `Documents/AutoRun/<file>.landmarks.json`.
///
/// With `-SwimLabProbeCount n`, `SwimLabProbeImage` is a prefix instead and
/// the stills `<prefix>.0.rgba` to `<prefix>.(n-1).rgba` are tracked in VIDEO
/// mode at 40 ms apart, as one clip on the 25 fps grid.
enum ExtractionProbe {
    static func runIfRequested() {
        let defaults = UserDefaults.standard
        guard let file = defaults.string(forKey: "SwimLabProbeImage") else { return }
        let sequenceCount = defaults.integer(forKey: "SwimLabProbeCount")
        let width = defaults.integer(forKey: "SwimLabProbeWidth")
        let height = defaults.integer(forKey: "SwimLabProbeHeight")
        let manager = FileManager.default
        let documents = manager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let output = documents.appendingPathComponent("AutoRun", isDirectory: true)
        try? manager.createDirectory(at: output, withIntermediateDirectories: true)
        var report: [String: Any] = ["file": file]
        func pixels(_ name: String) throws -> CVPixelBuffer {
            let rgba = try Data(contentsOf: documents.appendingPathComponent(name))
            guard width > 0, height > 0, rgba.count == width * height * 4 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { throw CocoaError(.fileReadUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            rgba.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                for y in 0..<height {
                    for x in 0..<width {
                        let from = (y * width + x) * 4
                        let to = y * stride + x * 4
                        base[to] = source[from + 2]
                        base[to + 1] = source[from + 1]
                        base[to + 2] = source[from]
                        base[to + 3] = 255
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return buffer
        }
        func named(_ result: PoseLandmarkerResult) -> Any {
            guard let pose = result.landmarks.first else { return NSNull() }
            let names = ["nose": 0, "l_shoulder": 11, "r_shoulder": 12, "l_elbow": 13, "r_elbow": 14,
                         "l_wrist": 15, "r_wrist": 16, "l_hip": 23, "r_hip": 24]
            return names.mapValues { index in
                ["x": Double(pose[index].x), "y": Double(pose[index].y),
                 "visibility": pose[index].visibility?.doubleValue ?? 0]
            }
        }
        do {
            let options = PoseLandmarkerOptions()
            options.baseOptions.modelAssetPath = Bundle.main.path(forResource: "pose_landmarker_full", ofType: "task")!
            options.runningMode = sequenceCount > 0 ? .video : .image
            options.numPoses = 1
            let landmarker = try PoseLandmarker(options: options)
            if sequenceCount > 0 {
                var sequence: [Any] = []
                for index in 0..<sequenceCount {
                    let image = try MPImage(pixelBuffer: pixels("\(file).\(index).rgba"))
                    let stamp = Int((Double(index) / 25 * 1000 + 0.5).rounded(.down))
                    sequence.append(named(try landmarker.detect(videoFrame: image, timestampInMilliseconds: stamp)))
                }
                report["sequence"] = sequence
            } else {
                report["landmarks"] = named(try landmarker.detect(image: MPImage(pixelBuffer: pixels(file))))
            }
        } catch {
            report["error"] = "\(error)"
        }
        let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: output.appendingPathComponent("\(file).landmarks.json"), options: .atomic)
    }
}
#endif
