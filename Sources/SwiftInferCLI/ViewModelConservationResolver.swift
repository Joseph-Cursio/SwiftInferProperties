import Foundation
import SwiftInferCore

/// Conservation — a `*count*` Int field tracks a sibling collection's size.
public enum ViewModelConservationResolver {

    /// One count field, and what it should equal.
    struct Check: Equatable {
        let counter: String
        /// `nil` when nothing says which of several collections it counts. Checking it against the
        /// wrong one would refute an invariant nobody claimed.
        let predicate: String?
        let collections: [String]
    }

    /// One entry per count field, in field order: the invariants
    /// `ViewModelInteractionAnalyzer` proposes, one for one.
    static func checks(_ candidate: ViewModelCandidate) -> [Check] {
        // One list declared in both branches of an `#if` is still one list.
        let collections = candidate.stateFields
            .filter { ViewModelNameHeuristics.isCollection($0.typeText) }
            .reduce(into: [String]()) { if !$0.contains($1.name) { $0.append($1.name) } }
        guard !collections.isEmpty else { return [] }
        return candidate.stateFields
            .filter {
                $0.name.lowercased().contains("count") && ViewModelNameHeuristics.stripOptional($0.typeText) == "Int"
            }
            .map { counter in
                let predicate = counted(by: counter.name, among: collections)
                    .map { "probe.\(counter.name) == probe.\($0).count" }
                return Check(counter: counter.name, predicate: predicate, collections: collections)
            }
    }

    /// The first predicate that a `count` `Int` field equals a sibling collection's `count`, or
    /// `nil`. The survey uses `checks`, which covers every count.
    public static func resolve(_ candidate: ViewModelCandidate) -> String? {
        checks(candidate).lazy.compactMap(\.predicate).first
    }

    /// The only collection there is, or the one `counter` names: `trackCount` counts `tracks`.
    private static func counted(by counter: String, among collections: [String]) -> String? {
        guard collections.count > 1 else { return collections.first }
        let name = counter.lowercased()
        // Only the one affix: `accountCount` counts `accounts`. Both prefixes, since `countOffers`
        // starts with `countof` too.
        let stems = name.hasSuffix("count") ? [name.dropLast(5)]
            : ["count", "countof"].filter(name.hasPrefix).map { name.dropFirst($0.count) }
        let plurals = stems.filter { !$0.isEmpty }.flatMap { stem in
            [stem, stem + "s", stem + "es"] + (stem.hasSuffix("y") ? [stem.dropLast() + "ies"] : [])
        }
        return collections.first { plurals.contains($0.lowercased()[...]) }
    }
}
