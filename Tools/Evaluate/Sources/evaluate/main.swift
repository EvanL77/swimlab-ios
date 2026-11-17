// Scores the Swift engine against hand counts, as swimlab-web's
// `node test/evaluate.mjs` does, and prints the same columns.
//
//   swift run --package-path Tools/Evaluate evaluate <labels.json> [landmarks-dir]
//
// `landmarks-dir` holds `<clip>.json` landmark files (default: the folder of
// labels.json). Point it at the folder Tools/run-clips.sh writes to score
// what the iOS app extracted.
import AnalysisEngine
import Foundation

struct Fixture: Decodable {
    let fps: Double
    let frames: [LandmarkFrame]
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: evaluate <labels.json> [landmarks-dir]\n".utf8))
    exit(1)
}
let labelsURL = URL(fileURLWithPath: arguments[1])
let directory = arguments.count >= 3
    ? URL(fileURLWithPath: arguments[2], isDirectory: true)
    : labelsURL.deletingLastPathComponent()

let labels = try JSONSerialization.jsonObject(with: Data(contentsOf: labelsURL)) as! [String: Any]
// labels.json keeps clips in file order; JSONSerialization does not, so read the order from the text.
let labelsText = try String(contentsOf: labelsURL, encoding: .utf8)
let clips = labels["clips"] as! [String: [String: Any]]
let order = clips.keys.sorted {
    labelsText.range(of: "\"\($0)\"")!.lowerBound < labelsText.range(of: "\"\($1)\"")!.lowerBound
}

func pct(_ value: Double) -> String { String(format: "%.0f%%", value) }

var rows: [[String]] = [["clip", "manual", "app", "delta", "warned", "regime", "pose (clip)", "pose", "wrist", "gap", "rhythm"]]
var scored: [(absDelta: Int, warned: Bool)] = []
for name in order {
    let file = directory.appendingPathComponent("\(name).json")
    guard FileManager.default.fileExists(atPath: file.path) else {
        print("skipping \(name): no \(name).json in \(directory.path)")
        continue
    }
    let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: file))
    let result = try StrokeAnalysisEngine().analyze(frames: fixture.frames, fps: fixture.fps)
    let label = clips[name]!
    let manual = (label["manual"] as? [Int]) ?? [(label["manual"] as! Int)]
    let low = manual.min()!, high = manual.max()!
    let count = result.strokes.strokeCount
    let delta = count < low ? count - low : count > high ? count - high : 0
    let poseAll = 100.0 * Double(fixture.frames.filter { $0.landmarks != nil }.count) / Double(fixture.frames.count)
    let warned = result.isWarned()
    let tracking = result.tracking
    rows.append([
        name,
        manual.map(String.init).joined(separator: "/"),
        String(count),
        delta > 0 ? "+\(delta)" : String(delta),
        warned ? "yes" : "",
        result.cycleRegime ? "cycle x2" : "stroke",
        pct(poseAll),
        pct(tracking.posePct),
        pct(tracking.bestWristPct),
        String(format: "%.2fs", tracking.bestWristGapS),
        String(format: "%.2f", result.periodicityStrength),
    ])
    scored.append((abs(delta), warned))
}

let widths = rows[0].indices.map { column in rows.map { $0[column].count }.max()! }
for (index, row) in rows.enumerated() {
    print(row.enumerated().map { $0.element.padding(toLength: widths[$0.offset], withPad: " ", startingAt: 0) }.joined(separator: "  "))
    if index == 0 { print(widths.map { String(repeating: "-", count: $0) }.joined(separator: "  ")) }
}
func within(_ list: [(absDelta: Int, warned: Bool)]) -> String { "\(list.filter { $0.absDelta <= 1 }.count)/\(list.count)" }
print("within ±1 of the hand count: \(within(scored)) overall, \(within(scored.filter { !$0.warned })) where the app shows no warning")
