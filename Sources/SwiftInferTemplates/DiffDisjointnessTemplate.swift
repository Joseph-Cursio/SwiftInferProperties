import Foundation
import PropertyLawCore
import SwiftInferCore

/// The **diff** role — a function named like a difference (`generateDiff`,
/// `diffBetween`, `compare…`) whose return type carries a *complementary* pair of
/// `[T]` members (`addedRules` / `removedRules`, `inserted` / `deleted`,
/// `onlyInFirst` / `onlyInSecond`). Those two lists are **disjoint** in any
/// correctly computed diff — an element is added or removed, never both.
///
/// This is the structural, refutable law `generateDiff` owes. It is NOT a
/// round-trip (there is no `apply(diff)` and `ConfigDiff` is lossy — the road-test
/// says so); disjointness is what a diff owes *by virtue of being a diff*, and a
/// diff whose `added` and `removed` overlap has double-counted a key. Shapes-aware
/// (it reads the return type's members), so it gets its own collection pass.
public enum DiffDisjointnessTemplate {

    /// Diff verbs matched as a lower-cased *substring* of the name (so
    /// `generateDiff` matches `diff`, not just a prefix).
    public static let diffVerbs: [String] = ["diff", "delta", "compare", "changes"]

    /// Complementary member-name marker pairs. Two `[T]` members whose names
    /// contain opposite markers are the disjoint pair.
    public static let complementaryMarkers: [(String, String)] = [
        ("added", "removed"), ("insert", "delete"), ("insert", "remove"),
        ("addition", "removal"), ("onlyinfirst", "onlyinsecond"),
        ("gained", "lost"), ("new", "old"),
    ]

    /// `DiffDisjointnessMatch` lives in Core rather than here (#477) — see
    /// `SelectionSubsetTemplate.Match` for why one definition serves both the caveat and the
    /// carried payload.
    typealias Match = DiffDisjointnessMatch

    /// The `diff-disjointness` suggestion for `summary` (return type from `shapesByName`), or `nil`.
    public static func suggest(
        for summary: FunctionSummary,
        shapesByName: [String: TypeShape]
    ) -> Suggestion? {
        guard let match = disjointMatch(for: summary, shapesByName: shapesByName) else { return nil }
        return ConstraintRunner.suggest(constraint: makeConstraint(match: match), subject: summary)
    }

    static func disjointMatch(
        for summary: FunctionSummary,
        shapesByName: [String: TypeShape]
    ) -> Match? {
        guard hasDiffName(summary.name),
              !summary.isMutating,
              !summary.isAsync,
              !summary.isThrows,
              let returnType = summary.returnTypeText,
              let shape = shapesByName[lastComponent(returnType)],
              let pair = disjointPair(in: shape) else {
            return nil
        }
        return Match(
            diffType: shape.name,
            memberA: pair.memberA,
            memberB: pair.memberB,
            elementType: pair.element
        )
    }

    /// A complementary `[T]` member pair and the element type they share.
    struct DisjointPair: Equatable {
        let memberA: String
        let memberB: String
        let element: String
    }

    /// The complementary `[T]` member pair in `shape`, or nil.
    ///
    /// The two names must match apart from the marker. `addedFiles` and `removedRules` list
    /// different things, so a correct diff may hold the same value in both. So may two lists of
    /// `IndexPath`: a deleted row counts in the old table and an inserted one in the new.
    static func disjointPair(in shape: TypeShape) -> DisjointPair? {
        let arrayMembers: [(name: String, element: String)] = shape.storedMembers.compactMap { member in
            FilterSubsetTemplate.arrayElement(of: member.typeName).map { (member.name, $0) }
        }
        for (leftMarker, rightMarker) in complementaryMarkers {
            for left in arrayMembers where left.element != "IndexPath" {
                guard let subject = subject(of: left.name, without: leftMarker) else { continue }
                if let right = arrayMembers.first(where: {
                    $0.element == left.element && Self.subject(of: $0.name, without: rightMarker) == subject
                }) {
                    return DisjointPair(memberA: left.name, memberB: right.name, element: left.element)
                }
            }
        }
        return nil
    }

    /// What `name` lists, once `marker` and any past-tense ending are taken out: `insertedRows` and
    /// `deletedRows` both give `rows`. `nil` when the name doesn't hold the marker.
    private static func subject(of name: String, without marker: String) -> String? {
        let lowered = name.lowercased()
        guard let range = lowered.range(of: marker) else { return nil }
        var rest = lowered[range.upperBound...]
        let ending = ["insert": "ed", "delete": "d", "remove": "d"][marker] ?? ""
        if rest.hasPrefix(ending) { rest = rest.dropFirst(ending.count) }
        return String(lowered[..<range.lowerBound]) + String(rest)
    }

    static func makeConstraint(match: Match) -> Constraint<FunctionSummary> {
        Constraint<FunctionSummary>(
            templateName: "diff-disjointness",
            appliesTo: { _ in true },
            signals: { _ in Self.signals(match: match) },
            evidence: { [$0.inferenceEvidence] },
            identity: { summary in
                SuggestionIdentity(
                    canonicalInput: "diff-disjointness|" + IdempotenceTemplate.canonicalSignature(of: summary)
                )
            },
            carrier: { $0.containingTypeName },
            carrierType: { $0.parameters.first?.typeText ?? $0.containingTypeName },
            caveats: { _ in Self.makeCaveats(match: match) },
            match: { _ in .diffDisjointness(match) }
        )
    }

    static func signals(match: Match) -> [Signal] {
        [
            Signal(
                kind: .orderedCodomainSignature,
                weight: 20,
                detail: "Diff shape: returns \(match.diffType) with complementary lists "
                    + "`\(match.memberA)` / `\(match.memberB)`"
            ),
            Signal(
                kind: .exactNameMatch,
                weight: 15,
                detail: "Curated diff verb match — the added and removed lists of a diff are disjoint"
            ),
        ]
    }

    private static func hasDiffName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return diffVerbs.contains { lowered.contains($0) }
    }

    /// The last dotted component of a type spelling: `YAMLConfigurationEngine.ConfigDiff`
    /// → `ConfigDiff`, `ConfigDiff` → `ConfigDiff`.
    static func lastComponent(_ type: String) -> String {
        String(type.split(separator: ".").last ?? Substring(type))
    }

    static func makeCaveats(match: Match) -> [String] {
        [
            "THE LAW IS `Set(result.\(match.memberA)).isDisjoint(with: Set(result.\(match.memberB)))` — "
                + "in a correct diff an element is added OR removed, never both. Overlap means a key was "
                + "double-counted (a `\\` that should be `subtracting` computed the wrong way, say).",
            "IT IS A CHARACTERISATION, not a round-trip: `\(match.diffType)` records membership changes, "
                + "not the values needed to reconstruct one side from the other. Disjointness is what it "
                + "owes by virtue of being a diff; the round-trip `apply(diff(a,b), a) == b` would need an "
                + "`apply` that does not exist (and richer diff values).",
            "The element type must be Hashable for `Set` / `isDisjoint`; this tool does not verify "
                + "conformance — confirm before applying.",
        ]
    }
}
