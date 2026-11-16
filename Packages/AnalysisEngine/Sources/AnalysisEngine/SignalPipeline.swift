import Foundation

enum SignalPipeline {
    static func buildSignal(
        frames: [LandmarkFrame],
        wrist: WristSide,
        configuration: AnalysisConfiguration = .phase0
    ) -> [Double] {
        let wristName: LandmarkName = wrist == .left ? .leftWrist : .rightWrist
        let requiredTorsoLandmarks: [LandmarkName] = [
            .leftShoulder,
            .rightShoulder,
            .leftHip,
            .rightHip,
        ]

        return frames.map { frame in
            guard
                let landmarks = frame.landmarks,
                let wristLandmark = landmarks[wristName],
                wristLandmark.y.isFinite,
                wristLandmark.visibility.isFinite,
                wristLandmark.visibility > configuration.visibilityThreshold
            else {
                return .nan
            }

            let torsoLandmarks = requiredTorsoLandmarks.compactMap { landmarks[$0] }
            guard
                torsoLandmarks.count == requiredTorsoLandmarks.count,
                torsoLandmarks.allSatisfy({
                    $0.x.isFinite
                        && $0.y.isFinite
                        && $0.visibility.isFinite
                        && $0.visibility > configuration.visibilityThreshold
                }),
                let leftShoulder = landmarks[.leftShoulder],
                let rightShoulder = landmarks[.rightShoulder],
                let leftHip = landmarks[.leftHip],
                let rightHip = landmarks[.rightHip]
            else {
                return .nan
            }

            let leftTorsoLength = distance(from: leftShoulder, to: leftHip)
            let rightTorsoLength = distance(from: rightShoulder, to: rightHip)
            let torsoLength = (leftTorsoLength + rightTorsoLength) / 2.0
            guard torsoLength >= 1e-6 else {
                return .nan
            }

            let midShoulderY = (leftShoulder.y + rightShoulder.y) / 2.0
            let value = (wristLandmark.y - midShoulderY) / torsoLength
            return value.isFinite ? value : .nan
        }
    }

    static func combineRaw(left: [Double], right: [Double]) -> [Double] {
        precondition(left.count == right.count, "Wrist signals must have equal lengths.")

        return zip(left, right).map { leftValue, rightValue in
            switch (leftValue.isNaN, rightValue.isNaN) {
            case (true, true):
                return .nan
            case (true, false):
                return rightValue
            case (false, true):
                return leftValue
            case (false, false):
                return (leftValue + rightValue) / 2.0
            }
        }
    }

    static func detectActiveWindow(
        signal: [Double],
        fps: Double,
        configuration: AnalysisConfiguration = .phase0
    ) -> Range<Int> {
        precondition(fps.isFinite && fps > 0, "Frame rate must be finite and positive.")

        let count = signal.count
        let validValues = signal.filter { !$0.isNaN }
        let filled: [Double]
        if validValues.isEmpty {
            filled = Array(repeating: 0.0, count: count)
        } else {
            let mean = validValues.reduce(0.0, +) / Double(validValues.count)
            filled = signal.map { $0.isNaN ? mean : $0 }
        }

        let window = max(3, Int(configuration.activeWindowSeconds * fps))
        guard count > window else {
            return 0..<count
        }

        let halfWindow = window / 2
        let overallStandardDeviation = populationStandardDeviation(filled)
        let threshold = 0.3 * overallStandardDeviation
        var active = filled.indices.map { index in
            let lowerBound = max(0, index - halfWindow)
            let upperBound = min(count, index + halfWindow)
            return populationStandardDeviation(filled[lowerBound..<upperBound]) > threshold
        }

        // Keep a momentary lull from splitting one continuous swim bout and
        // making the longest-run rule discard everything on one side. Match
        // interpolation's strict threshold and bounded-run requirement:
        // leading/trailing inactivity and gaps at or above the limit remain.
        let maximumGapFrames = pythonRoundedInt(
            configuration.maxInterpolationGapSeconds * fps
        )
        var gapIndex = 0
        while gapIndex < active.count {
            guard !active[gapIndex] else {
                gapIndex += 1
                continue
            }

            let gapStart = gapIndex
            while gapIndex < active.count, !active[gapIndex] {
                gapIndex += 1
            }
            let gapEnd = gapIndex

            if gapEnd - gapStart < maximumGapFrames,
               gapStart > 0,
               gapEnd < active.count {
                for index in gapStart..<gapEnd {
                    active[index] = true
                }
            }
        }

        var bestRange = 0..<0
        var index = 0
        while index < count {
            guard active[index] else {
                index += 1
                continue
            }

            let start = index
            while index < count, active[index] {
                index += 1
            }
            if index - start > bestRange.count {
                bestRange = start..<index
            }
        }

        return bestRange.isEmpty ? 0..<count : bestRange
    }

    static func interpolateShortGaps(
        signal: [Double],
        fps: Double,
        configuration: AnalysisConfiguration = .phase0
    ) -> (signal: [Double], excluded: [Range<Int>]) {
        precondition(fps.isFinite && fps > 0, "Frame rate must be finite and positive.")

        var output = signal
        let maximumGapFrames = pythonRoundedInt(
            configuration.maxInterpolationGapSeconds * fps
        )
        var excluded: [Range<Int>] = []
        var index = 0

        while index < output.count {
            guard output[index].isNaN else {
                index += 1
                continue
            }

            let start = index
            while index < output.count, output[index].isNaN {
                index += 1
            }
            let end = index
            let gapLength = end - start

            if gapLength < maximumGapFrames, start > 0, end < output.count {
                let leftValue = output[start - 1]
                let rightValue = output[end]
                let intervalCount = Double(end - (start - 1))
                for gapIndex in start..<end {
                    let fraction = Double(gapIndex - (start - 1)) / intervalCount
                    output[gapIndex] = leftValue + fraction * (rightValue - leftValue)
                }
            } else {
                excluded.append(start..<end)
            }
        }

        return (output, excluded)
    }

    static func savgolWindowFrames(
        fps: Double,
        configuration: AnalysisConfiguration = .phase0
    ) -> Int {
        precondition(fps.isFinite && fps > 0, "Frame rate must be finite and positive.")
        precondition(
            configuration.savgolPolynomialOrder >= 0,
            "Savitzky-Golay polynomial order cannot be negative."
        )

        var window = pythonRoundedInt(configuration.smoothingWindowSeconds * fps)
        window = max(configuration.savgolPolynomialOrder + 1, window)
        if window.isMultiple(of: 2) {
            window += 1
        }
        return window
    }

    static func smooth(
        signal: [Double],
        fps: Double,
        configuration: AnalysisConfiguration = .phase0
    ) -> [Double] {
        let window = savgolWindowFrames(fps: fps, configuration: configuration)
        let polynomialOrder = configuration.savgolPolynomialOrder
        var output = Array(repeating: Double.nan, count: signal.count)
        var index = 0

        while index < signal.count {
            guard !signal[index].isNaN else {
                index += 1
                continue
            }

            let start = index
            while index < signal.count, !signal[index].isNaN {
                index += 1
            }
            let end = index

            guard end - start >= window else {
                output.replaceSubrange(start..<end, with: signal[start..<end])
                continue
            }

            let segment = Array(signal[start..<end])
            let smoothedSegment = smoothSegment(
                segment,
                window: window,
                polynomialOrder: polynomialOrder
            )
            output.replaceSubrange(start..<end, with: smoothedSegment)
        }

        return output
    }

    private static func distance(from first: PoseLandmark, to second: PoseLandmark) -> Double {
        let deltaX = first.x - second.x
        let deltaY = first.y - second.y
        return (deltaX * deltaX + deltaY * deltaY).squareRoot()
    }

    private static func populationStandardDeviation<C: Collection>(
        _ values: C
    ) -> Double where C.Element == Double {
        guard !values.isEmpty else {
            return .nan
        }
        let mean = values.reduce(0.0, +) / Double(values.count)
        let squaredDifferenceSum = values.reduce(0.0) { partialResult, value in
            let difference = value - mean
            return partialResult + difference * difference
        }
        return (squaredDifferenceSum / Double(values.count)).squareRoot()
    }

    private static func pythonRoundedInt(_ value: Double) -> Int {
        Int(value.rounded(.toNearestOrEven))
    }

    /// Fits the same local least-squares polynomial that scipy's
    /// `savgol_filter(..., mode="interp")` uses. Edge samples evaluate a fit
    /// over the first or last complete window instead of padding the signal.
    private static func smoothSegment(
        _ segment: [Double],
        window: Int,
        polynomialOrder: Int
    ) -> [Double] {
        let halfWindow = window / 2

        return segment.indices.map { outputIndex in
            let windowStart: Int
            if outputIndex < halfWindow {
                windowStart = 0
            } else if outputIndex >= segment.count - halfWindow {
                windowStart = segment.count - window
            } else {
                windowStart = outputIndex - halfWindow
            }

            let samples = segment[windowStart..<(windowStart + window)]
            let xOffset = windowStart - outputIndex
            return polynomialValueAtZero(
                samples: samples,
                xOffset: xOffset,
                order: polynomialOrder
            ) ?? segment[outputIndex]
        }
    }

    /// Solves the small normal equation for a local polynomial expressed around
    /// the requested output sample. Its constant coefficient is the fitted
    /// value at that sample.
    private static func polynomialValueAtZero<C: Collection>(
        samples: C,
        xOffset: Int,
        order: Int
    ) -> Double? where C.Element == Double {
        let dimension = order + 1
        var normalMatrix = Array(
            repeating: Array(repeating: 0.0, count: dimension),
            count: dimension
        )
        var rightHandSide = Array(repeating: 0.0, count: dimension)

        for (sampleOffset, sample) in samples.enumerated() {
            let x = Double(xOffset + sampleOffset)
            var powers = Array(repeating: 1.0, count: 2 * order + 1)
            if powers.count > 1 {
                for exponent in 1..<powers.count {
                    powers[exponent] = powers[exponent - 1] * x
                }
            }

            for row in 0..<dimension {
                rightHandSide[row] += powers[row] * sample
                for column in 0..<dimension {
                    normalMatrix[row][column] += powers[row + column]
                }
            }
        }

        guard let coefficients = solve(
            matrix: normalMatrix,
            rightHandSide: rightHandSide
        ) else {
            return nil
        }
        return coefficients[0]
    }

    private static func solve(
        matrix: [[Double]],
        rightHandSide: [Double]
    ) -> [Double]? {
        var matrix = matrix
        var rightHandSide = rightHandSide
        let dimension = rightHandSide.count

        for column in 0..<dimension {
            guard let pivotRow = (column..<dimension).max(by: {
                abs(matrix[$0][column]) < abs(matrix[$1][column])
            }) else {
                return nil
            }
            guard abs(matrix[pivotRow][column]) > Double.ulpOfOne else {
                return nil
            }

            if pivotRow != column {
                matrix.swapAt(pivotRow, column)
                rightHandSide.swapAt(pivotRow, column)
            }

            for row in (column + 1)..<dimension {
                let factor = matrix[row][column] / matrix[column][column]
                guard factor != 0 else {
                    continue
                }
                for entry in column..<dimension {
                    matrix[row][entry] -= factor * matrix[column][entry]
                }
                rightHandSide[row] -= factor * rightHandSide[column]
            }
        }

        var solution = Array(repeating: 0.0, count: dimension)
        for row in (0..<dimension).reversed() {
            var remainder = rightHandSide[row]
            if row + 1 < dimension {
                for column in (row + 1)..<dimension {
                    remainder -= matrix[row][column] * solution[column]
                }
            }
            solution[row] = remainder / matrix[row][row]
        }
        return solution
    }
}
