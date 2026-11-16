import Foundation
import XCTest
@testable import AnalysisEngine

final class ModelContractTests: XCTestCase {
    func testAllCanonicalFixturesDecodeWithStrictlyIncreasingTimestamps() throws {
        let contract = try FixtureLoader.decode(ExpectedContract.self, named: "expected.json")
        let diagnostics = try FixtureLoader.decode(
            DiagnosticContract.self,
            named: "intermediates.json"
        )

        XCTAssertEqual(
            Set(contract.expected.keys),
            [
                "ben_landmarks.json",
                "jcc_v2_landmarks.json",
                "yt_short_closeup_landmarks.json",
            ]
        )
        XCTAssertEqual(Set(diagnostics.fixtures.keys), Set(contract.expected.keys))
        XCTAssertEqual(diagnostics.schemaVersion, 1)
        XCTAssertEqual(diagnostics.numericToleranceAbsolute, 1e-6)

        for filename in contract.expected.keys.sorted() {
            let fixture = try FixtureLoader.decode(LandmarkFixture.self, named: filename)
            XCTAssertFalse(fixture.video.isEmpty)
            XCTAssertGreaterThan(fixture.fps, 0)
            XCTAssertGreaterThan(fixture.width, 0)
            XCTAssertGreaterThan(fixture.height, 0)
            XCTAssertFalse(fixture.model.isEmpty)
            XCTAssertFalse(fixture.frames.isEmpty)

            for (previous, current) in zip(fixture.frames, fixture.frames.dropFirst()) {
                XCTAssertLessThan(previous.tMS, current.tMS, "Duplicate timestamp in \(filename)")
            }
        }
    }

    func testLandmarkDictionaryEncodesAsObjectAndNoPoseAsExplicitNull() throws {
        let landmark = PoseLandmark(x: 0.25, y: 0.75, visibility: 0.9)
        let poseFrame = LandmarkFrame(tMS: 10, landmarks: [.leftWrist: landmark])
        let noPoseFrame = LandmarkFrame(tMS: 11, landmarks: nil)

        let encoder = JSONEncoder()
        let poseObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(poseFrame)) as? [String: Any]
        )
        let landmarksObject = try XCTUnwrap(poseObject["landmarks"] as? [String: Any])
        XCTAssertNotNil(landmarksObject[LandmarkName.leftWrist.rawValue])

        let noPoseObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(noPoseFrame)) as? [String: Any]
        )
        XCTAssertTrue(noPoseObject["landmarks"] is NSNull)
    }

    func testMergedEventContributionAndMetricConversions() throws {
        let later = ObservedPeak(wrist: .right, frameIndex: 20, tMS: 2_000)
        let earlier = ObservedPeak(wrist: .left, frameIndex: 19, tMS: 1_990)
        let event = MergedEvent(observedPeaks: [later, earlier], strokeContribution: 2)

        XCTAssertEqual(event.tMS, 1_990)
        XCTAssertEqual(event.observedPeaks, [earlier, later])
        XCTAssertEqual(event.strokeContribution, 2)

        let metrics = AnalysisMetrics(strokeCount: 13, strokeIntervalSeconds: 1.2)
        XCTAssertEqual(metrics.cycleCount, 6.5)
        XCTAssertEqual(metrics.secondsPerStroke, 1.2)
        XCTAssertEqual(try XCTUnwrap(metrics.strokesPerMinute), 50.0, accuracy: 1e-12)
        XCTAssertEqual(
            try XCTUnwrap(metrics.strokesPerSecond),
            1.0 / 1.2,
            accuracy: 1e-12
        )
    }
}
