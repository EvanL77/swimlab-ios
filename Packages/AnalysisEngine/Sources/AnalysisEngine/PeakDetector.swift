import Foundation

/// The subset of `scipy.signal.find_peaks` used by the Phase 0 pipeline.
///
/// SciPy delegates equal-height distance ties to NumPy's unstable sort, whose
/// permutation is not a portable contract. This implementation deliberately
/// defines those otherwise-ambiguous ties as rightmost-first. The frozen
/// fixture signals contain no conflicting equal-height peaks.
enum PeakDetector {
    /// Finds local maxima, optionally applying SciPy-compatible distance and
    /// prominence filters.
    ///
    /// Distance filtering happens before prominence filtering, matching
    /// `scipy.signal.find_peaks`. When equal-height peaks conflict, the
    /// rightmost peak wins by our stable tie rule; remaining results are
    /// returned in ascending order.
    static func findPeaks(
        _ values: [Double],
        minimumProminence: Double? = nil,
        minimumDistance: Int? = nil
    ) -> [Int] {
        precondition(values.allSatisfy(\.isFinite), "Peak detection requires finite values.")
        if let minimumDistance {
            precondition(minimumDistance >= 1, "Minimum peak distance must be at least one.")
        }

        var peaks = localMaxima(in: values)

        if let minimumDistance {
            peaks = suppressNearbyPeaks(
                peaks,
                in: values,
                minimumDistance: minimumDistance
            )
        }

        if let minimumProminence {
            peaks = peaks.filter {
                prominence(of: $0, in: values) >= minimumProminence
            }
        }

        return peaks
    }

    /// Returns strict maxima and the floor midpoint of each flat maximum.
    private static func localMaxima(in values: [Double]) -> [Int] {
        guard values.count >= 3 else { return [] }

        var peaks: [Int] = []
        var index = 1

        while index < values.count - 1 {
            guard values[index] > values[index - 1] else {
                index += 1
                continue
            }

            var rightEdge = index
            while rightEdge + 1 < values.count,
                  values[rightEdge + 1] == values[index] {
                rightEdge += 1
            }

            if rightEdge < values.count - 1,
               values[rightEdge] > values[rightEdge + 1] {
                peaks.append((index + rightEdge) / 2)
            }

            index = rightEdge + 1
        }

        return peaks
    }

    /// Greedily retains peaks by descending height. Index is the deterministic
    /// tiebreaker for equal priorities, whose SciPy ordering is unspecified.
    private static func suppressNearbyPeaks(
        _ peaks: [Int],
        in values: [Double],
        minimumDistance: Int
    ) -> [Int] {
        let priorityOrder = peaks.sorted { left, right in
            if values[left] != values[right] {
                return values[left] > values[right]
            }
            return left > right
        }

        var selected: [Int] = []
        selected.reserveCapacity(priorityOrder.count)

        for peak in priorityOrder {
            let isFarEnough = selected.allSatisfy {
                abs(peak - $0) >= minimumDistance
            }
            if isFarEnough {
                selected.append(peak)
            }
        }

        return selected.sorted()
    }

    /// Computes topographic prominence without SciPy's optional `wlen` limit.
    /// Equal-height samples do not stop the basin search; only a strictly
    /// higher sample does.
    private static func prominence(of peak: Int, in values: [Double]) -> Double {
        let peakHeight = values[peak]

        var leftMinimum = peakHeight
        var left = peak
        while left >= 0, values[left] <= peakHeight {
            leftMinimum = min(leftMinimum, values[left])
            left -= 1
        }

        var rightMinimum = peakHeight
        var right = peak
        while right < values.count, values[right] <= peakHeight {
            rightMinimum = min(rightMinimum, values[right])
            right += 1
        }

        return peakHeight - max(leftMinimum, rightMinimum)
    }
}
