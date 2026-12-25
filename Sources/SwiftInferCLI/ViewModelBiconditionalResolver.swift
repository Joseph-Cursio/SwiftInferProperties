import Foundation
import SwiftInferCore

/// Biconditional — a Bool flag holds iff a paired Optional is present
/// (paired by a shared name stem: `isLoading` ⟺ `loadingTask`).
public enum ViewModelBiconditionalResolver {
    /// One flag that pairs with an Optional.
    struct Check: Equatable {
        let flag: String
        let predicate: String
    }

    /// One entry per flag that pairs, in field order: the invariants
    /// `ViewModelInteractionAnalyzer` proposes, one for one.
    static func checks(_ candidate: ViewModelCandidate) -> [Check] {
        let optionals = candidate.stateFields.filter { ViewModelNameHeuristics.isOptional($0.typeText) }
        return candidate.stateFields.compactMap { flag in
            guard ViewModelNameHeuristics.isBool(flag.typeText) else { return nil }
            let stem = ViewModelNameHeuristics.booleanStem(flag.name)
            guard stem.count >= 3,
                  let match = optionals.first(where: { $0.name.lowercased().contains(stem) }) else { return nil }
            return Check(flag: flag.name, predicate: "probe.\(flag.name) == (probe.\(match.name) != nil)")
        }
    }

    /// The first predicate tying a `Bool` flag to its name-paired Optional's presence, or `nil` if
    /// none pair. The survey uses `checks`, which covers every flag.
    public static func resolve(_ candidate: ViewModelCandidate) -> String? {
        checks(candidate).first?.predicate
    }
}

// Field-shape helpers live in `ViewModelNameHeuristics` (Core), shared with
// `ViewModelInteractionAnalyzer`.
