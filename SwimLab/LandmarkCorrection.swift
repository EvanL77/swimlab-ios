import Foundation

/// Post-extraction cleanup of MediaPipe landmark streams.
///
/// These operate on the raw per-frame output and exist because MediaPipe has
/// no memory of which physical arm it called "left" a frame ago.
enum LandmarkCorrection {

    // MARK: - L/R label un-swapping

    /// Only relabel when BOTH wrists are confidently seen. This is deliberately
    /// the same bar the analysis trusts (`visionConfidenceThreshold`).
    ///
    /// Setting it lower is actively harmful, and measurably so. In side-view
    /// freestyle the far arm is occluded most of the time and MediaPipe emits
    /// noisy guesses for it; a permissive gate lets that noise win the
    /// continuity comparison and drag the *well-tracked* near arm onto the
    /// other label. Measured on `ben.MOV`: at 0.1 the corrector cut teleports
    /// 58→40 but scattered the good arm across both labels, collapsing
    /// best-wrist tracking from 93.5% to 74.7% of pose frames — straight
    /// through the Phase 0 gate's 80% floor. At 0.5 best-wrist is preserved
    /// exactly (93.5%) while teleports still drop to 50.
    ///
    /// The rule: if we cannot clearly see both hands, we cannot know they were
    /// mislabeled, so leave them alone.
    private static let anchorConfidence: Float = visionConfidenceThreshold
    /// A swap must beat the direct assignment by this margin (normalized
    /// units) before it is applied — without it the corrector oscillates when
    /// the two wrists are genuinely close together mid-stroke.
    private static let swapMargin = 0.05

    /// Re-assigns left/right arm labels using frame-to-frame continuity.
    ///
    /// MediaPipe swaps its left/right interpretation as the body rolls in a
    /// side view — the failure Phase 0 first suspected on 2026-07-06. Measured
    /// on `ben.MOV`: of the wrist positions that jump more than 15% of the
    /// frame width in a single frame, **82% land closer to where the *other*
    /// wrist just was** than to their own previous position. That is a label
    /// swap, not motion. Visually it is the "marker jumps onto the wrong arm"
    /// artifact.
    ///
    /// For each frame, compare the cost of keeping labels against swapping:
    ///
    ///     direct  = d(refL, curL) + d(refR, curR)
    ///     swapped = d(refL, curR) + d(refR, curL)
    ///
    /// and flip the arm chain when swapping is clearly cheaper. References
    /// track the last *confident* position per side, so a run of weak frames
    /// cannot drag the anchor along with it.
    ///
    /// **Expect a modest ~14% reduction in jumps, not a fix.** Only swaps that
    /// happen while both hands are clearly visible can be corrected safely, and
    /// those are the minority. The rest are genuine mis-detections of an arm
    /// that is underwater or behind the torso — no relabeling recovers a
    /// landmark the model never saw. See docs/05-findings-log.md, 2026-08-22.
    static func unswapArmLabels(_ frames: [LandmarkFrame]) -> [LandmarkFrame] {
        var references: [LandmarkName: CGPoint] = [:]
        var corrected: [LandmarkFrame] = []
        corrected.reserveCapacity(frames.count)

        let chain: [(LandmarkName, LandmarkName)] = [
            (.leftWrist, .rightWrist),
            (.leftElbow, .rightElbow)
        ]

        for frame in frames {
            guard var landmarks = frame.landmarks else {
                corrected.append(frame)
                continue
            }

            let usable = chain.allSatisfy { left, right in
                guard let l = landmarks[left], let r = landmarks[right] else { return false }
                return l.visibility > anchorConfidence
                    && r.visibility > anchorConfidence
                    && references[left] != nil
                    && references[right] != nil
            }

            if usable {
                var direct = 0.0
                var swapped = 0.0
                for (left, right) in chain {
                    guard let l = landmarks[left], let r = landmarks[right],
                          let refL = references[left], let refR = references[right] else { continue }
                    direct += distance(refL, l.point) + distance(refR, r.point)
                    swapped += distance(refL, r.point) + distance(refR, l.point)
                }

                if swapped < direct - swapMargin {
                    for (left, right) in chain {
                        let held = landmarks[left]
                        landmarks[left] = landmarks[right]
                        landmarks[right] = held
                    }
                }
            }

            for (left, right) in chain {
                for name in [left, right] {
                    if let landmark = landmarks[name], landmark.visibility > anchorConfidence {
                        references[name] = landmark.point
                    }
                }
            }

            corrected.append(LandmarkFrame(tMS: frame.tMS, landmarks: landmarks))
        }

        return corrected
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }
}
