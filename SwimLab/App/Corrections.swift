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
            Self.strokeCount(times) == 1 ? "Removed a stroke" : "Removed \(Self.strokeCount(times)) strokes"
        case .keep(_, let times):
            times.isEmpty ? "None missing" : times.count == 1 ? "Kept a stroke" : "Kept \(times.count) strokes"
        }
    }

    /// Times this close together are one stroke on screen.
    private static func strokeCount(_ times: [Double]) -> Int {
        var shown: [Double] = []
        for time in times where !StrokeEdits.hasStroke(near: time, in: shown) { shown.append(time) }
        return shown.count
    }

    /// What a history adds up to, in the form the engine's edit call and the
    /// flag filter take. Removing a stroke that an earlier entry added
    /// cancels the add, as on the web.
    struct Totals: Equatable {
        var addedMS: [Double] = []
        var removedMS: [Double] = []
        var dismissed: Set<String> = []
        var keptMS: [Double] = []
    }

    /// The times to record when the swimmer removes the strokes shown at
    /// `times`. An older add can be hidden by a stroke a newer counter found in
    /// the same place; it is cancelled too, or it would show up instead.
    static func removal(of times: [Double], base: [Double], addedMS: [Double]) -> [Double] {
        times.flatMap { time in
            addedMS.filter { StrokeEdits.hasStroke(near: $0, in: [time]) } + (base.contains(time) ? [time] : [])
        }
    }

    static func totals(of history: [Correction]) -> Totals {
        var totals = Totals()
        for correction in history {
            switch correction.action {
            case .add(let times):
                totals.addedMS.append(contentsOf: times)
            case .remove(let times):
                for time in times {
                    if let index = totals.addedMS.firstIndex(of: time) {
                        totals.addedMS.remove(at: index)
                    } else {
                        totals.removedMS.append(time)
                    }
                }
            case .keep(let flagID, let times):
                totals.dismissed.insert(flagID)
                totals.keptMS.append(contentsOf: times)
            }
        }
        return totals
    }
}
