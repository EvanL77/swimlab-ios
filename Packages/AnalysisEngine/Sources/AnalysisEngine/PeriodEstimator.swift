import Foundation

/// Frozen Phase 0 autocorrelation estimator.
///
/// NaN gaps are deliberately compacted before mean removal, so a lag measures
/// retained samples rather than elapsed frames across excluded gaps.
enum PeriodEstimator {
    static func dominantPeriodFrames(
        signal: [Double],
        fps: Double,
        configuration: AnalysisConfiguration
    ) throws -> (frames: Double?, strength: Double) {
        try Task.checkCancellation()
        guard fps.isFinite, fps > 0 else { return (nil, 0.0) }

        // Canonical signals use NaN for gaps. Treat any other non-finite value
        // as a gap too so malformed public input cannot poison the estimator.
        let values = signal.filter(\.isFinite)
        let minimumSamples = Int(2.0 * configuration.minimumPeriodSeconds * fps)
        guard values.count >= minimumSamples else { return (nil, 0.0) }

        let mean = values.reduce(0.0, +) / Double(values.count)
        let centered = values.map { $0 - mean }

        // np.allclose(x, 0) with NumPy's default atol. Its relative tolerance
        // contributes nothing when the reference value is exactly zero.
        guard !centered.allSatisfy({ abs($0) <= 1e-8 }) else {
            return (nil, 0.0)
        }

        let lowerBound = max(1, Int(configuration.minimumPeriodSeconds * fps))
        let upperBound = min(centered.count - 1, Int(configuration.maximumPeriodSeconds * fps))
        guard upperBound > lowerBound else { return (nil, 0.0) }

        // The peak search only reads these lags. Computing the full
        // autocorrelation costs O(n²) on long videos for no change in result.
        var autocorrelation = Array(repeating: 0.0, count: upperBound)
        for lag in autocorrelation.indices {
            if lag != 0 && lag < lowerBound { continue }
            if lag.isMultiple(of: 64) {
                try Task.checkCancellation()
            }
            var value = 0.0
            for index in 0..<(centered.count - lag) {
                value += centered[index] * centered[index + lag]
            }
            autocorrelation[lag] = value
        }

        let zeroLag = autocorrelation[0]
        for index in lowerBound..<upperBound {
            autocorrelation[index] /= zeroLag
        }
        try Task.checkCancellation()

        // Python passes ac[lo:hi] to scipy.find_peaks. The slice is exclusive
        // at `hi`, and both slice endpoints are ineligible to be peaks.
        let searchWindow = Array(autocorrelation[lowerBound..<upperBound])
        let relativePeaks = localMaximumIndices(in: searchWindow)
        guard let firstPeak = relativePeaks.first else { return (nil, 0.0) }

        var bestLag = lowerBound + firstPeak
        for relativePeak in relativePeaks.dropFirst() {
            let lag = lowerBound + relativePeak
            // np.argmax keeps the first occurrence when strengths tie.
            if autocorrelation[lag] > autocorrelation[bestLag] {
                bestLag = lag
            }
        }

        return (Double(bestLag), autocorrelation[bestLag])
    }

    /// Bare `scipy.signal.find_peaks` semantics: strict neighboring values and
    /// the lower middle index for an even-width flat peak.
    private static func localMaximumIndices(in values: [Double]) -> [Int] {
        guard values.count >= 3 else { return [] }

        var peaks: [Int] = []
        var index = 1
        let finalIndex = values.count - 1

        while index < finalIndex {
            guard values[index] > values[index - 1] else {
                index += 1
                continue
            }

            let plateauStart = index
            var plateauEnd = index
            while plateauEnd + 1 < values.count,
                  values[plateauEnd + 1] == values[plateauStart] {
                plateauEnd += 1
            }

            if plateauEnd < finalIndex,
               values[plateauEnd] > values[plateauEnd + 1] {
                peaks.append((plateauStart + plateauEnd) / 2)
            }

            index = max(index + 1, plateauEnd + 1)
        }

        return peaks
    }
}
