import Foundation

public enum AnalysisError: LocalizedError, Equatable, Sendable {
    case noFrames
    case invalidFrameRate
    case invalidConfiguration(String)
    case negativeTimestamp(index: Int)
    case nonIncreasingTimestamp(index: Int)

    public var errorDescription: String? {
        switch self {
        case .noFrames:
            "There are no pose frames to analyze."
        case .invalidFrameRate:
            "The video frame rate must be finite and greater than zero."
        case .invalidConfiguration(let message):
            message
        case .negativeTimestamp(let index):
            "Pose frame \(index) has a negative timestamp."
        case .nonIncreasingTimestamp(let index):
            "Pose frame \(index) does not have a strictly increasing timestamp."
        }
    }
}

/// Deterministic Phase 0 stroke analysis over raw MediaPipe landmark frames.
public struct StrokeAnalysisEngine: Sendable {
    public let configuration: AnalysisConfiguration

    public init(configuration: AnalysisConfiguration = .phase0) {
        self.configuration = configuration
    }

    public func analyze(
        frames: [LandmarkFrame],
        fps: Double
    ) throws -> StrokeAnalysisResult {
        try analyzeWithTrace(frames: frames, fps: fps).result
    }

    func analyzeWithTrace(
        frames: [LandmarkFrame],
        fps: Double
    ) throws -> (result: StrokeAnalysisResult, trace: StrokeAnalysisTrace) {
        try validate(frames: frames, fps: fps)
        try Task.checkCancellation()

        let leftRaw = SignalPipeline.buildSignal(
            frames: frames,
            wrist: .left,
            configuration: configuration
        )
        let rightRaw = SignalPipeline.buildSignal(
            frames: frames,
            wrist: .right,
            configuration: configuration
        )
        let combinedRaw = SignalPipeline.combineRaw(left: leftRaw, right: rightRaw)
        let activeRange = SignalPipeline.detectActiveWindow(
            signal: combinedRaw,
            fps: fps,
            configuration: configuration
        )

        var wristTraces: [WristSide: WristAnalysisTrace] = [:]
        for (wrist, rawSignal) in [(WristSide.left, leftRaw), (.right, rightRaw)] {
            try Task.checkCancellation()
            let interpolation = SignalPipeline.interpolateShortGaps(
                signal: rawSignal,
                fps: fps,
                configuration: configuration
            )
            let smoothed = SignalPipeline.smooth(
                signal: interpolation.signal,
                fps: fps,
                configuration: configuration
            )
            let period = try PeriodEstimator.dominantPeriodFrames(
                signal: Array(smoothed[activeRange]),
                fps: fps,
                configuration: configuration
            )
            wristTraces[wrist] = WristAnalysisTrace(
                rawSignal: rawSignal,
                filledSignal: interpolation.signal,
                smoothedSignal: smoothed,
                excludedGaps: interpolation.excluded,
                periodFrames: period.frames,
                periodicityStrength: period.strength,
                signalStandardDeviation: nil,
                prominence: nil,
                distanceFrames: nil,
                candidatePeakIndices: [],
                peakIndices: []
            )
        }

        let selectedPeriod = selectPeriod(from: wristTraces)
        var allPeaks: [ObservedPeak] = []

        for wrist in WristSide.allCases {
            try Task.checkCancellation()
            guard var trace = wristTraces[wrist] else { continue }
            let validValues = trace.smoothedSignal.filter(\.isFinite)
            guard !validValues.isEmpty else {
                wristTraces[wrist] = trace
                continue
            }

            let mean = validValues.reduce(0.0, +) / Double(validValues.count)
            let standardDeviation = populationStandardDeviation(validValues)
            let filledForPeaks = trace.smoothedSignal.map { $0.isFinite ? $0 : mean }
            let distance = selectedPeriod.frames.map {
                max(1, Int(0.7 * $0))
            } ?? max(1, Int(0.5 * fps))
            let prominence = configuration.prominenceStandardDeviationFraction
                * standardDeviation
            let candidates = PeakDetector.findPeaks(
                filledForPeaks,
                minimumProminence: prominence,
                minimumDistance: distance
            )
            let peaks = candidates.filter {
                trace.smoothedSignal[$0].isFinite && activeRange.contains($0)
            }

            trace.signalStandardDeviation = standardDeviation
            trace.prominence = prominence
            trace.distanceFrames = distance
            trace.candidatePeakIndices = candidates
            trace.peakIndices = peaks
            wristTraces[wrist] = trace

            allPeaks.append(contentsOf: peaks.map {
                ObservedPeak(wrist: wrist, frameIndex: $0, tMS: frames[$0].tMS)
            })
        }
        try Task.checkCancellation()

        allPeaks.sort { left, right in
            if left.tMS != right.tMS { return left.tMS < right.tMS }
            if left.wrist != right.wrist { return left.wrist == .left }
            return left.frameIndex < right.frameIndex
        }

        let deduplicationToleranceSeconds = selectedPeriod.frames.map {
            0.35 * ($0 / fps)
        } ?? 0.4
        let mergedPeakGroups = merge(
            allPeaks,
            toleranceSeconds: deduplicationToleranceSeconds
        )
        let poseFrames = frames[activeRange].reduce(0) {
            $0 + ($1.landmarks == nil ? 0 : 1)
        }

        // Tracking coverage as the Phase 0 validator reports it: a wrist counts
        // as tracked where its signal is valid, as a share of pose frames.
        func coverage(_ raw: [Double]) -> WristCoverage {
            var gap = 0
            var run = 0
            var valid = 0
            for value in raw[activeRange] {
                if value.isFinite {
                    run = 0
                    valid += 1
                } else {
                    run += 1
                }
                gap = max(gap, run)
            }
            return WristCoverage(
                pctOfPose: 100.0 * Double(valid) / Double(max(1, poseFrames)),
                longestGapS: Double(gap) / fps
            )
        }
        let leftCoverage = coverage(leftRaw)
        let rightCoverage = coverage(rightRaw)
        let eventIntervals = zip(mergedPeakGroups, mergedPeakGroups.dropFirst()).map {
            (Double($1[0].tMS) - Double($0[0].tMS)) / 1_000.0
        }

        var acceptedIntervals: [Double] = []
        var observedInterval: Double?
        var cycleRegime = false
        if mergedPeakGroups.count >= 3 {
            let middle = median(eventIntervals)
            acceptedIntervals = eventIntervals.filter { $0 < 2.0 * middle }
            if !acceptedIntervals.isEmpty {
                let interval = median(acceptedIntervals)
                observedInterval = interval
                // Only infer whole arm cycles from a trustworthy rhythm. A clip
                // with one arm tracked well and the other poorly is one-armed
                // by construction, so it need not clear the full 1.8 s.
                let percents = [leftCoverage.pctOfPose, rightCoverage.pctOfPose]
                let oneSided = percents.max()! >= configuration.oneSidedMinimumBestWristPercent
                    && percents.min()! <= configuration.oneSidedMaximumOtherWristPercent
                cycleRegime = selectedPeriod.strength >= configuration.minimumPeriodicityStrength
                    && (interval > configuration.cycleMaximumStrokeSeconds
                        || (oneSided && interval > configuration.oneSidedMinimumCycleSeconds))
            }
        }

        let contribution = cycleRegime ? 2 : 1
        let mergedEvents = mergedPeakGroups.map {
            MergedEvent(observedPeaks: $0, strokeContribution: contribution)
        }
        let strokeInterval = observedInterval.map {
            cycleRegime ? $0 / 2.0 : $0
        }
        let metrics = AnalysisMetrics(
            strokeCount: mergedEvents.reduce(0) { $0 + $1.strokeContribution },
            strokeIntervalSeconds: strokeInterval
        )
        let activeEndMS = frames[min(activeRange.upperBound, frames.count - 1)].tMS
        let bestWrist: WristSide = leftCoverage.pctOfPose >= rightCoverage.pctOfPose ? .left : .right
        let best = bestWrist == .left ? leftCoverage : rightCoverage
        let posePct = 100.0 * Double(poseFrames) / Double(max(1, activeRange.count))
        let tracking = TrackingReport(
            posePct: posePct,
            bestWrist: bestWrist,
            bestWristPct: best.pctOfPose,
            bestWristGapS: best.longestGapS,
            left: leftCoverage,
            right: rightCoverage,
            ok: posePct >= TrackingGate.minPosePct
                && best.pctOfPose >= TrackingGate.minBestWristPct
                && best.longestGapS <= TrackingGate.maxBestWristGapS
        )

        // Per-stroke timestamps for a live counter. A group's own peak is one
        // stroke; in cycle regime it stands for a whole arm cycle, and the
        // second, untracked stroke is placed at the midpoint to the next
        // detected peak (or, for the last group, one stroke interval past it,
        // but no later than the end of the active swim).
        let strokeEvents: [StrokeEvent] = mergedPeakGroups.enumerated().map { index, peaks in
            let peakMS = Double(peaks[0].tMS)
            var times = [peakMS]
            if contribution == 2 {
                if index + 1 < mergedPeakGroups.count {
                    times.append((peakMS + Double(mergedPeakGroups[index + 1][0].tMS)) / 2.0)
                } else {
                    times.append(min(peakMS + (strokeInterval ?? 0) * 1_000.0, Double(activeEndMS)))
                }
            }
            return StrokeEvent(tMS: peakMS, contribution: contribution, peaks: peaks, strokeTimesMS: times)
        }
        let strokes = StrokeSet(
            edited: false,
            strokeCount: metrics.strokeCount,
            strokeTimesMS: strokeEvents.flatMap(\.strokeTimesMS).sorted(),
            events: strokeEvents,
            strokeIntervalS: strokeInterval,
            rateSpm: strokeInterval.flatMap { $0 != 0 ? 60.0 / $0 : nil },
            cycleRegime: cycleRegime,
            activeStartMS: Double(frames[activeRange.lowerBound].tMS),
            activeEndMS: Double(activeEndMS)
        )

        func publicTrace(_ wrist: WristSide) -> WristTrace {
            let trace = wristTraces[wrist]!
            return WristTrace(
                smoothed: trace.smoothedSignal,
                periodFrames: trace.periodFrames,
                periodicityStrength: trace.periodicityStrength,
                signalStandardDeviation: trace.signalStandardDeviation,
                prominence: trace.prominence,
                distanceFrames: trace.distanceFrames,
                peakIndices: trace.peakIndices
            )
        }

        let result = StrokeAnalysisResult(
            metrics: metrics,
            activeFrameRange: activeRange,
            activeWindowStartMS: frames[activeRange.lowerBound].tMS,
            activeWindowEndMS: activeEndMS,
            poseFramesInActiveWindow: poseFrames,
            selectedPeriodWrist: selectedPeriod.wrist,
            periodSeconds: selectedPeriod.frames.map { $0 / fps },
            periodicityStrength: selectedPeriod.strength,
            rawPeakCount: allPeaks.count,
            mergedEvents: mergedEvents,
            cycleRegime: cycleRegime,
            observedEventIntervalSeconds: observedInterval,
            strokes: strokes,
            tracking: tracking,
            trace: AnalysisTrace(left: publicTrace(.left), right: publicTrace(.right)),
            minimumPeriodicityStrength: configuration.minimumPeriodicityStrength
        )
        let trace = StrokeAnalysisTrace(
            combinedRawSignal: combinedRaw,
            activeFrameRange: activeRange,
            poseFramesInActiveWindow: poseFrames,
            wrists: wristTraces,
            selectedPeriodWrist: selectedPeriod.wrist,
            selectedPeriodFrames: selectedPeriod.frames,
            selectedPeriodicityStrength: selectedPeriod.strength,
            deduplicationToleranceSeconds: deduplicationToleranceSeconds,
            allPeaks: allPeaks,
            eventIntervalsSeconds: eventIntervals,
            acceptedIntervalsSeconds: acceptedIntervals,
            observedIntervalSeconds: observedInterval,
            strokeIntervalSeconds: strokeInterval
        )
        return (result, trace)
    }

    private func validate(frames: [LandmarkFrame], fps: Double) throws {
        guard !frames.isEmpty else { throw AnalysisError.noFrames }
        guard fps.isFinite, fps > 0 else { throw AnalysisError.invalidFrameRate }
        guard configuration.visibilityThreshold.isFinite,
              configuration.visibilityThreshold >= 0,
              configuration.visibilityThreshold <= 1,
              configuration.maxInterpolationGapSeconds.isFinite,
              configuration.maxInterpolationGapSeconds >= 0,
              configuration.smoothingWindowSeconds.isFinite,
              configuration.smoothingWindowSeconds > 0,
              configuration.savgolPolynomialOrder >= 0,
              configuration.prominenceStandardDeviationFraction.isFinite,
              configuration.prominenceStandardDeviationFraction >= 0,
              configuration.minimumPeriodSeconds.isFinite,
              configuration.minimumPeriodSeconds > 0,
              configuration.maximumPeriodSeconds.isFinite,
              configuration.maximumPeriodSeconds > configuration.minimumPeriodSeconds,
              configuration.minimumPeriodicityStrength.isFinite,
              configuration.cycleMaximumStrokeSeconds.isFinite,
              configuration.cycleMaximumStrokeSeconds > 0,
              configuration.activeWindowSeconds.isFinite,
              configuration.activeWindowSeconds > 0
        else {
            throw AnalysisError.invalidConfiguration(
                "Analysis configuration values are outside their supported ranges."
            )
        }

        for (index, frame) in frames.enumerated() {
            guard frame.tMS >= 0 else {
                throw AnalysisError.negativeTimestamp(index: index)
            }
            if index > 0, frame.tMS <= frames[index - 1].tMS {
                throw AnalysisError.nonIncreasingTimestamp(index: index)
            }
        }
    }

    private func selectPeriod(
        from traces: [WristSide: WristAnalysisTrace]
    ) -> (wrist: WristSide?, frames: Double?, strength: Double) {
        var selectedWrist: WristSide?
        var selectedFrames: Double?
        var selectedStrength = 0.0

        for wrist in WristSide.allCases {
            guard let trace = traces[wrist], let frames = trace.periodFrames else {
                continue
            }
            if selectedFrames == nil || trace.periodicityStrength > selectedStrength {
                selectedWrist = wrist
                selectedFrames = frames
                selectedStrength = trace.periodicityStrength
            }
        }
        return (selectedWrist, selectedFrames, selectedStrength)
    }

    private func merge(
        _ peaks: [ObservedPeak],
        toleranceSeconds: Double
    ) -> [[ObservedPeak]] {
        var groups: [[ObservedPeak]] = []
        for peak in peaks {
            guard let anchor = groups.last?.first else {
                groups.append([peak])
                continue
            }
            let separation = (Double(peak.tMS) - Double(anchor.tMS)) / 1_000.0
            if separation > toleranceSeconds {
                groups.append([peak])
            } else {
                groups[groups.count - 1].append(peak)
            }
        }
        return groups
    }

    private func populationStandardDeviation(_ values: [Double]) -> Double {
        let mean = values.reduce(0.0, +) / Double(values.count)
        let squaredDifferenceSum = values.reduce(0.0) {
            let difference = $1 - mean
            return $0 + difference * difference
        }
        return (squaredDifferenceSum / Double(values.count)).squareRoot()
    }

    private func median(_ values: [Double]) -> Double {
        precondition(!values.isEmpty, "A median requires at least one value.")
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2.0
        }
        return sorted[middle]
    }
}

struct WristAnalysisTrace: Sendable {
    let rawSignal: [Double]
    let filledSignal: [Double]
    let smoothedSignal: [Double]
    let excludedGaps: [Range<Int>]
    let periodFrames: Double?
    let periodicityStrength: Double
    var signalStandardDeviation: Double?
    var prominence: Double?
    var distanceFrames: Int?
    var candidatePeakIndices: [Int]
    var peakIndices: [Int]
}

struct StrokeAnalysisTrace: Sendable {
    let combinedRawSignal: [Double]
    let activeFrameRange: Range<Int>
    let poseFramesInActiveWindow: Int
    let wrists: [WristSide: WristAnalysisTrace]
    let selectedPeriodWrist: WristSide?
    let selectedPeriodFrames: Double?
    let selectedPeriodicityStrength: Double
    let deduplicationToleranceSeconds: Double
    let allPeaks: [ObservedPeak]
    let eventIntervalsSeconds: [Double]
    let acceptedIntervalsSeconds: [Double]
    let observedIntervalSeconds: Double?
    let strokeIntervalSeconds: Double?
}
