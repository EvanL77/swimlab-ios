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
enum ExtractionProbe {
    static func runIfRequested() {
        let defaults = UserDefaults.standard
        guard let file = defaults.string(forKey: "SwimLabProbeImage") else { return }
        let width = defaults.integer(forKey: "SwimLabProbeWidth")
        let height = defaults.integer(forKey: "SwimLabProbeHeight")
        let manager = FileManager.default
        let documents = manager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let output = documents.appendingPathComponent("AutoRun", isDirectory: true)
        try? manager.createDirectory(at: output, withIntermediateDirectories: true)
        var report: [String: Any] = ["file": file]
        do {
            let rgba = try Data(contentsOf: documents.appendingPathComponent(file))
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

            let options = PoseLandmarkerOptions()
            options.baseOptions.modelAssetPath = Bundle.main.path(forResource: "pose_landmarker_full", ofType: "task")!
            options.runningMode = .image
            options.numPoses = 1
            let landmarker = try PoseLandmarker(options: options)
            let result = try landmarker.detect(image: MPImage(pixelBuffer: buffer))
            if let pose = result.landmarks.first {
                let names = ["nose": 0, "l_shoulder": 11, "r_shoulder": 12, "l_elbow": 13, "r_elbow": 14,
                             "l_wrist": 15, "r_wrist": 16, "l_hip": 23, "r_hip": 24]
                report["landmarks"] = names.mapValues { index in
                    ["x": Double(pose[index].x), "y": Double(pose[index].y),
                     "visibility": pose[index].visibility?.doubleValue ?? 0]
                }
            } else {
                report["landmarks"] = NSNull()
            }
        } catch {
            report["error"] = "\(error)"
        }
        let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: output.appendingPathComponent("\(file).landmarks.json"), options: .atomic)
    }
}
#endif
