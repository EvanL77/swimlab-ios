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
        let bestWrist: WristSide = leftCoverage.pctOfPose >= rightCoverage.pctOfPose ? .left : .right
        let eventIntervals = zip(mergedPeakGroups, mergedPeakGroups.dropFirst()).map {
            (Double($1[0].tMS) - Double($0[0].tMS)) / 1_000.0
        }

        var acceptedIntervals: [Double] = []
        var observedInterval: Double?
        if mergedPeakGroups.count >= 3 {
            acceptedIntervals = accepted(eventIntervals)
            if !acceptedIntervals.isEmpty { observedInterval = median(acceptedIntervals) }
        }

        // One arm tracked well and the other poorly: only the tracked arm's
        // events are strokes to trust. The other wrist shows up in snatches,
        // and a stray peak from it would add two strokes that never happened.
        // That arm needs a rhythm of its own (a period and two events); without
        // one, all events count.
        let percents = [leftCoverage.pctOfPose, rightCoverage.pctOfPose]
        let oneSided = percents.max()! >= configuration.oneSidedMinimumBestWristPercent
            && percents.min()! <= configuration.oneSidedMaximumOtherWristPercent
        var armEvents: [[ObservedPeak]] = []
        var armPeriod: Int?
        if oneSided {
            let smoothed = wristTraces[bestWrist]!.smoothedSignal
            armPeriod = armPeriodFrames(signal: Array(smoothed[activeRange]), fps: fps)
            armEvents = spaceEvents(
                trackedArmEvents(mergedPeakGroups, wrist: bestWrist),
                smoothed: smoothed,
                minimumSeconds: 0.7 * (Double(armPeriod ?? 0) / fps)
            )
        }
        let armInterval = armEvents.count >= 2 && armPeriod != nil ? eventInterval(armEvents) : nil

        // Only infer whole arm cycles from a trustworthy rhythm. A one-sided
        // clip is one-armed by construction, so it need not clear the full 1.8 s.
        var cycleRegime = false
        if let interval = armInterval ?? observedInterval {
            cycleRegime = (armInterval != nil || selectedPeriod.strength >= configuration.minimumPeriodicityStrength)
                && (interval > configuration.cycleMaximumStrokeSeconds
                    || (oneSided && interval > configuration.oneSidedMinimumCycleSeconds))
        }

        let contribution = cycleRegime ? 2 : 1
        let mergedEvents = mergedPeakGroups.map {
            MergedEvent(observedPeaks: $0, strokeContribution: contribution)
        }
        let activeEndMS = frames[min(activeRange.upperBound, frames.count - 1)].tMS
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

        // In one-arm mode every counted event is a full cycle of the tracked
        // arm and takes its time from that arm's peak.
        let oneArm = cycleRegime && armInterval != nil
        var eventPeaks = mergedPeakGroups
        if oneArm, let armInterval {
            eventPeaks = fillSwappedEvents(
                armEvents,
                groups: mergedPeakGroups,
                trackedRaw: bestWrist == .left ? leftRaw : rightRaw,
                intervalSeconds: armInterval
            )
        }
        let measuredInterval = oneArm ? eventInterval(eventPeaks) : observedInterval
        let strokeInterval = measuredInterval.map { $0 / Double(contribution) }

        // Per-stroke timestamps for a live counter. An event's own peak is one
        // stroke; in cycle regime it stands for a whole arm cycle, and the
        // second, untracked stroke is placed at the midpoint to the next event.
        // After the last event it goes one stroke interval on. If the swim ends
        // well before, a one-arm clip leaves it out, as it was never swum; otherwise
        // the tracking is too loose to say, and it is held at the swim's end.
        var eventStrokeTimes: [[Double]] = eventPeaks.enumerated().map { index, peaks in
            let peakMS = Double(peaks[0].tMS)
            guard contribution == 2 else { return [peakMS] }
            if index + 1 < eventPeaks.count {
                return [peakMS, (peakMS + Double(eventPeaks[index + 1][0].tMS)) / 2.0]
            }
            let strokeMS = (strokeInterval ?? 0) * 1_000.0
            let lastMS = peakMS + strokeMS
            let latestMS = Double(activeEndMS) + configuration.tailToleranceStrokes * strokeMS
            return oneArm && lastMS > latestMS ? [peakMS] : [peakMS, min(lastMS, Double(activeEndMS))]
        }

        // The stroke before the first peak belongs to the untracked arm, and
        // the tracked wrist itself is often found late. Carry the rhythm back
        // while a swimmer is in view and moving that arm. These strokes belong
        // to the first event, as estimates.
        if oneArm, let first = eventPeaks.first?.first, let strokeInterval {
            let fromMS = Double(swimmerInViewSince(frames: frames, index: first.frameIndex, fps: fps))
            var leadIn: [Double] = []
            for step in stride(from: 1, through: 2 * configuration.leadInMaximumCycles, by: 1) {
                let time = jsRound(Double(first.tMS) - Double(step) * strokeInterval * 1_000.0)
                let travel = wristTravel(
                    frames: frames,
                    fromMS: time,
                    toMS: time + strokeInterval * 1_000.0,
                    wrist: bestWrist
                )
                if time < fromMS || travel < configuration.leadInMinimumTravel { break }
                leadIn.insert(time, at: 0)
            }
            eventStrokeTimes[0].insert(contentsOf: leadIn, at: 0)
        }
        let strokeEvents = zip(eventPeaks, eventStrokeTimes).map { peaks, times in
            StrokeEvent(tMS: Double(peaks[0].tMS), contribution: contribution, peaks: peaks, strokeTimesMS: times)
        }
        let strokeTimes = eventStrokeTimes.flatMap { $0 }.sorted()
        let metrics = AnalysisMetrics(
            strokeCount: strokeTimes.count,
            strokeIntervalSeconds: strokeInterval
        )
        let strokes = StrokeSet(
            edited: false,
            strokeCount: metrics.strokeCount,
            strokeTimesMS: strokeTimes,
            events: strokeEvents,
            strokeIntervalS: strokeInterval,
            rateSpm: strokeInterval.flatMap { $0 != 0 ? 60.0 / $0 : nil },
            cycleRegime: cycleRegime,
            // Lead-in strokes are part of the swim, as in StrokeEdits.
            activeStartMS: min(Double(frames[activeRange.lowerBound].tMS), strokeTimes.first ?? .infinity),
            activeEndMS: Double(activeEndMS),
            measuredStartMS: Double(frames[activeRange.lowerBound].tMS)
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
            strokeIntervalSeconds: observedInterval.map { $0 / Double(contribution) }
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
              configuration.activeWindowSeconds > 0,
              (0...100).contains(configuration.leadInMaximumCycles),
              configuration.leadInMinimumTravel.isFinite,
              configuration.leadInMinimumTravel >= 0,
              configuration.tailToleranceStrokes.isFinite,
              configuration.tailToleranceStrokes >= 0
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

    /// Intervals of 2x the median or more span an excluded gap or a missed stroke.
    private func accepted(_ intervals: [Double]) -> [Double] {
        let middle = median(intervals)
        return intervals.filter { $0 < 2.0 * middle }
    }

    /// Median seconds between events; needs at least two events.
    private func eventInterval(_ events: [[ObservedPeak]]) -> Double {
        median(accepted(zip(events, events.dropFirst()).map {
            (Double($1[0].tMS) - Double($0[0].tMS)) / 1_000.0
        }))
    }

    /// The events the tracked wrist had a peak in, that peak first.
    private func trackedArmEvents(_ groups: [[ObservedPeak]], wrist: WristSide) -> [[ObservedPeak]] {
        groups
            .filter { group in group.contains { $0.wrist == wrist } }
            .map { group in group.filter { $0.wrist == wrist } + group.filter { $0.wrist != wrist } }
    }

    /// The tracked arm's cycle by autocorrelation in real time: a dropout
    /// counts as no evidence (zero) where it happened. `PeriodEstimator` closes
    /// the gaps up instead, which shortens the cycle on a clip with long
    /// dropouts.
    private func armPeriodFrames(signal: [Double], fps: Double) -> Int? {
        let valid = signal.filter(\.isFinite)
        guard !valid.isEmpty else { return nil }
        let mean = valid.reduce(0.0, +) / Double(valid.count)
        let centered = signal.map { $0.isFinite ? $0 - mean : 0.0 }
        func correlation(at lag: Int) -> Double {
            var sum = 0.0
            for index in 0..<(centered.count - lag) { sum += centered[index] * centered[index + lag] }
            return sum
        }
        let zero = correlation(at: 0)
        let low = max(1, Int(configuration.minimumPeriodSeconds * fps))
        let high = min(centered.count - 1, Int(configuration.maximumPeriodSeconds * fps))
        guard zero > 0, high > low else { return nil }
        let values = (low..<high).map { correlation(at: $0) / zero }
        // The first of equal maxima wins, as in the web app.
        var best: Int?
        for peak in PeakDetector.findPeaks(values) where best == nil || values[peak] > values[best!] {
            best = peak
        }
        guard let best, values[best] >= configuration.minimumPeriodicityStrength else { return nil }
        return best + low
    }

    /// Of events closer together than `minimumSeconds`, keep the higher peak:
    /// the first frame after a dropout can pass for a peak while the arm is
    /// already on its way.
    private func spaceEvents(
        _ events: [[ObservedPeak]],
        smoothed: [Double],
        minimumSeconds: Double
    ) -> [[ObservedPeak]] {
        let heights = events.map { smoothed[$0[0].frameIndex] }
        var kept: [Int] = []
        for index in events.indices.sorted(by: { heights[$0] != heights[$1] ? heights[$0] > heights[$1] : $0 < $1 })
        where kept.allSatisfy({
            abs(Double(events[$0][0].tMS) - Double(events[index][0].tMS)) / 1_000.0 >= minimumSeconds
        }) {
            kept.append(index)
        }
        return kept.sorted().map { events[$0] }
    }

    /// MediaPipe can give the tracked arm the other label for a moment. A peak
    /// from the other wrist counts if the tracked one has no signal there and
    /// the peak is on its rhythm: within 0.3 of a whole number of cycles from
    /// the events on both sides. The far arm's own strokes fall halfway between.
    /// If the tracked wrist's own peak in that event is just where its signal
    /// cuts in or out, the other wrist saw the real one, and the event takes its
    /// time from there.
    private func fillSwappedEvents(
        _ armEvents: [[ObservedPeak]],
        groups: [[ObservedPeak]],
        trackedRaw: [Double],
        intervalSeconds: Double
    ) -> [[ObservedPeak]] {
        func onRhythm(from: [ObservedPeak], to: [ObservedPeak]) -> Bool {
            let cycles = (Double(to[0].tMS) - Double(from[0].tMS)) / 1_000.0 / intervalSeconds
            return cycles >= 0.7 && abs(cycles - jsRound(cycles)) <= 0.3
        }
        func missing(_ index: Int) -> Bool { !trackedRaw.indices.contains(index) || !trackedRaw[index].isFinite }
        let events = armEvents.map { group -> [ObservedPeak] in
            let edge = group[0].frameIndex
            guard missing(edge - 1) || missing(edge + 1),
                  let seen = group.firstIndex(where: { missing($0.frameIndex) })
            else { return group }
            var reordered = group
            reordered.insert(reordered.remove(at: seen), at: 0)
            return reordered
        }
        guard var last = events.first else { return [] }
        var filled = [last]
        for next in events.dropFirst() {
            for group in groups where group[0].tMS > last[0].tMS && group[0].tMS < next[0].tMS {
                if missing(group[0].frameIndex), onRhythm(from: last, to: group), onRhythm(from: group, to: next) {
                    filled.append(group)
                    last = group
                }
            }
            filled.append(next)
            last = next
        }
        return filled
    }

    /// How far the wrist moves along the body within [fromMS, toMS), in torso
    /// lengths. Low-visibility positions count: this asks if the arm is moving
    /// at all, where the wrist is by definition not tracked well.
    private func wristTravel(frames: [LandmarkFrame], fromMS: Double, toMS: Double, wrist: WristSide) -> Double {
        var lowest = Double.infinity
        var highest = -Double.infinity
        for frame in frames where Double(frame.tMS) >= fromMS && Double(frame.tMS) < toMS {
            guard let landmarks = frame.landmarks,
                  let hand = landmarks[wrist == .left ? .leftWrist : .rightWrist],
                  let leftShoulder = landmarks[.leftShoulder],
                  let rightShoulder = landmarks[.rightShoulder],
                  let leftHip = landmarks[.leftHip],
                  let rightHip = landmarks[.rightHip]
            else { continue }
            let shoulderX = (leftShoulder.x + rightShoulder.x) / 2.0
            let shoulderY = (leftShoulder.y + rightShoulder.y) / 2.0
            let torsoX = shoulderX - (leftHip.x + rightHip.x) / 2.0
            let torsoY = shoulderY - (leftHip.y + rightHip.y) / 2.0
            let along = ((hand.x - shoulderX) * torsoX + (hand.y - shoulderY) * torsoY)
                / (torsoX * torsoX + torsoY * torsoY)
            guard along.isFinite else { continue }
            lowest = min(lowest, along)
            highest = max(highest, along)
        }
        return highest > lowest ? highest - lowest : 0
    }

    /// Time of the earliest frame reachable back from `index` without a dropout
    /// of `maxInterpolationGapSeconds` or more in the detected pose.
    private func swimmerInViewSince(frames: [LandmarkFrame], index: Int, fps: Double) -> Int {
        let maximumGap = Int((configuration.maxInterpolationGapSeconds * fps).rounded(.toNearestOrEven))
        var earliest = index
        var frame = index - 1
        while frame >= 0, earliest - frame <= maximumGap {
            if frames[frame].landmarks != nil { earliest = frame }
            frame -= 1
        }
        return frames[earliest].tMS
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
