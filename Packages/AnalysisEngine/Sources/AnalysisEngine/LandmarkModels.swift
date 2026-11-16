import Foundation

/// The nine MediaPipe landmarks retained by the analysis contract.
public enum LandmarkName: String, CaseIterable, Codable, Sendable {
    case nose
    case leftShoulder = "l_shoulder"
    case rightShoulder = "r_shoulder"
    case leftElbow = "l_elbow"
    case rightElbow = "r_elbow"
    case leftWrist = "l_wrist"
    case rightWrist = "r_wrist"
    case leftHip = "l_hip"
    case rightHip = "r_hip"
}

/// A top-left-origin, normalized landmark and its MediaPipe visibility score.
public struct PoseLandmark: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let visibility: Float

    public init(x: Double, y: Double, visibility: Float) {
        self.x = x
        self.y = y
        self.visibility = visibility
    }
}

/// One monotonically timestamped sample from the raw pose model output.
///
/// `landmarks == nil` means no pose was detected. Encoding always writes the
/// `landmarks` key, using an explicit JSON `null` for that state.
public struct LandmarkFrame: Identifiable, Codable, Equatable, Sendable {
    public var id: Int { tMS }

    public let tMS: Int
    public let landmarks: [LandmarkName: PoseLandmark]?

    private enum CodingKeys: String, CodingKey {
        case tMS = "t_ms"
        case landmarks
    }

    public init(tMS: Int, landmarks: [LandmarkName: PoseLandmark]?) {
        self.tMS = tMS
        self.landmarks = landmarks
    }

    /// Decodes landmark names from JSON object keys rather than Swift's
    /// alternating-array representation for enum-keyed dictionaries.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tMS = try container.decode(Int.self, forKey: .tMS)
        let named = try container.decodeIfPresent(
            [String: PoseLandmark].self,
            forKey: .landmarks
        )
        landmarks = named.map { raw in
            Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in
                LandmarkName(rawValue: key).map { ($0, value) }
            })
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tMS, forKey: .tMS)
        if let landmarks {
            let named = Dictionary(
                uniqueKeysWithValues: landmarks.map { ($0.key.rawValue, $0.value) }
            )
            try container.encode(named, forKey: .landmarks)
        } else {
            try container.encodeNil(forKey: .landmarks)
        }
    }
}
