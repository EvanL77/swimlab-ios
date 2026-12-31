import AnalysisEngine
import Foundation

/// One change the swimmer made to the count: a review answer, or a stroke
/// added or removed by hand. The session keeps them in order; the strokes on
/// screen are always the engine's `StrokeEdits` applied to what the history
/// adds up to, so undoing any one entry is just leaving it out.
struct Correction: Identifiable, Equatable, Codable {
    enum Action: Equatable, Codable {
        /// Strokes added: a gap answered "missed", or one added by hand.
        case add([Double])
        /// Strokes taken out: a doubtful stroke answered "not a stroke", or
        /// one removed by hand.
        case remove([Double])
        /// A flag answered "as counted": the flag closes and its strokes
        /// stay, now marked as kept after review. Empty for a gap answered
        /// "none missed".
        case keep(flagID: String, timesMS: [Double])
    }

    let id: Int
    let action: Action
    /// Where it happened, for the label and for jumping to it.
    let atMS: Double
    let fromReview: Bool

    var label: String {
        switch action {
        case .add(let times):
            times.count == 1 ? "Added a stroke" : "Added \(times.count) strokes"
        case .remove(let times):
            times.count == 1 ? "Removed a stroke" : "Removed \(times.count) strokes"
        case .keep(_, let times):
            times.isEmpty ? "None missing" : times.count == 1 ? "Kept a stroke" : "Kept \(times.count) strokes"
        }
    }

    /// What a history adds up to, in the form the engine's edit call and the
    /// flag filter take. Removing a stroke that an earlier entry added
    /// cancels the add. A newer counter may since have found that stroke by
    /// itself, there or close by, so its own is taken out too.
    struct Totals: Equatable {
        var addedMS: [Double] = []
        var removedMS: [Double] = []
        var dismissed: Set<String> = []
        var keptMS: [Double] = []
    }

    static func totals(of history: [Correction]) -> Totals {
        var totals = Totals()
        for correction in history {
            switch correction.action {
            case .add(let times):
                totals.addedMS.append(contentsOf: times)
            case .remove(let times):
                for time in times {
                    totals.removedMS.append(time)
                    totals.addedMS.removeAll { StrokeEdits.hasStroke(near: $0, in: [time]) }
                }
            case .keep(let flagID, let times):
                totals.dismissed.insert(flagID)
                totals.keptMS.append(contentsOf: times)
            }
        }
        return totals
    }
}
