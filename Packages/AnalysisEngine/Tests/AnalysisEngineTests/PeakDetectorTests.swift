import XCTest
@testable import AnalysisEngine

final class PeakDetectorTests: XCTestCase {
    func testFlatPlateausUseFloorMidpoint() {
        let values = [0.0, 2, 2, 0, 1, 1, 1, 0]

        XCTAssertEqual(PeakDetector.findPeaks(values), [1, 5])
    }

    func testMinimumProminenceUsesTheHigherBasinFloorAndIsInclusive() {
        let values = [0.0, 3, 1, 2, 1, 4, 0]

        XCTAssertEqual(
            PeakDetector.findPeaks(values, minimumProminence: 2),
            [1, 5]
        )
    }

    func testMinimumDistancePrefersTallerNearbyPeaks() {
        let values = [0.0, 5, 0, 4, 0, 3, 0]

        XCTAssertEqual(
            PeakDetector.findPeaks(values, minimumDistance: 3),
            [1, 5]
        )
    }

    func testEqualHeightDistanceTiesPreferTheRightmostPeak() {
        let values = [0.0, 5, 0, 5, 0, 5, 0, 5, 0]

        XCTAssertEqual(
            PeakDetector.findPeaks(values, minimumDistance: 3),
            [3, 7]
        )
    }

    func testDistanceSelectionPrecedesProminenceFiltering() {
        let values = [0.0, 10, 4.8, 4.8, 4.8, 5, 0, 4, 0]

        XCTAssertEqual(
            PeakDetector.findPeaks(
                values,
                minimumProminence: 1,
                minimumDistance: 3
            ),
            [1]
        )
    }
}
