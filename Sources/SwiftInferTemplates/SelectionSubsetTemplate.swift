import Foundation
import PropertyLawCore
import SwiftInferCore

/// The **selection** role — `filter-subset`'s sibling for when the collection the
/// result is a subset of lives *inside a container argument* rather than being
/// passed directly. `layerChain(URL, ConfigTree) -> [DiscoveredConfig]` returns a
/// subset of `ConfigTree.configs`, so it owes `Set(result) ⊆ Set(container.configs)`
/// — a law `filter-subset` cannot see because no argument is a bare
/// `[DiscoveredConfig]`. (SwiftLintRuleStudio road-test, cause 1: no selection
/// template named `layerChain`'s shape, so it fell to the `f(x)==f(x)` tautology.)
/// `ConfigTree` has since gained a second `[DiscoveredConfig]` that `layerChain` also reads. The law
/// over `configs` alone is false there, and the template declines it.
///
/// Shapes-aware: it consults the corpus `TypeShape` index to find the container's
/// `[T]`-typed member, so it can't live in the shapes-free single-function
/// registry — it gets its own collection pass, like `partition`.
///
/// **Name-gated, deliberately.** A `(X, Container) -> [T]` that *derives* new
/// elements from the container (a `map`) has the same shape and would fail subset;
/// only a `select` / `applicable` / `layer` name asserts selection. Once one does,
/// the **name is the contract** — which is why this is a member of
/// `Refutability.roleEntailedTemplates`, Possible-tier on score and reaching a
/// default run through the role-entailed path rather than `--include-possible`.
///
/// **The verb list was trimmed to make that true (#476).** It carried `collect`,
/// `gather` and `resolve`, which are ACCUMULATION and DERIVATION verbs: nothing
/// about `collectParticipants(diagram)` or `resolveLinks(index)` promises the
/// result's elements came out of the container, so subset was being claimed as
/// owed on names that never owed it. The surviving verbs all name a choice among
/// things the container already holds, and `FilterSubsetTemplate`'s
/// `nameAnnouncesASecondOperation` gate applies here too — see that type for the
/// measured exhibit (`filterThenMap`) and why a verb PREFIX cannot bound a
/// compound name.
public enum SelectionSubsetTemplate {

    /// Selection verb prefixes (lower-cased). A name beginning with one asserts
    /// the function *selects* a sub-collection of a container it was handed.
    /// `gather`, `collect` and `resolve` were REMOVED here (#476). They name building a
    /// collection or turning one thing into another, not choosing among what a container
    /// already holds, so they promise no membership and cannot carry role-entailment.
    /// `layer` / `chain` / `ancestor` / `lineage` / `descendant` stay: each names a walk that
    /// RETURNS nodes of the structure it was handed.
    public static let curatedVerbPrefixes: [String] = [
        "select", "filter", "keep", "retain", "matching", "applicable",
        "restrict", "only", "pick", "choose",
        "layer", "chain", "ancestor", "lineage", "descendant",
    ]

    /// The resolved container/member/element for a matching selection.
    ///
    /// `SelectionSubsetMatch` lives in Core rather than here (#477) because it is carried on the
    /// `Suggestion`: one definition, so the payload a writer reads and the value the caveat is
    /// built from cannot drift apart.
    typealias Match = SelectionSubsetMatch

    /// The `selection-subset` suggestion for `summary` (container from `shapesByName`), or `nil`.
    public static func suggest(
        for summary: FunctionSummary,
        shapesByName: [String: TypeShape]
    ) -> Suggestion? {
        guard let match = selectionMatch(for: summary, shapesByName: shapesByName) else { return nil }
        return ConstraintRunner.suggest(constraint: makeConstraint(match: match), subject: summary)
    }

    /// The container type to generate for the emitted law, or nil when no match.
    static func containerType(
        for summary: FunctionSummary,
        shapesByName: [String: TypeShape]
    ) -> String? {
        selectionMatch(for: summary, shapesByName: shapesByName)?.containerType
    }

    /// Matches a non-mutating, non-throwing, synchronous function with a selection
    /// name that returns `[T]` and takes a *container* argument (a corpus type with
    /// a `[T]` stored member) — but NO bare `[T]` argument (that is `filter-subset`).
    ///
    /// **Exactly one collection in reach may hold the result**, counting the arguments, their
    /// stored members and those of a method's own type. With two, nothing in the signature says
    /// which one the function selects from. Taking the first proposed `result ⊆ Tree.ignored` for a
    /// function that filters `Tree.configs`. Members a shape doesn't list are not counted, such as
    /// computed or inherited ones and a `let` that already has a value, nor are lists behind a
    /// typealias. With one of those as the real source, the law can still name the wrong collection.
    static func selectionMatch(
        for summary: FunctionSummary,
        shapesByName: [String: TypeShape]
    ) -> Match? {
        guard hasSelectionName(summary.name),
              !summary.isMutating,
              !summary.isAsync,
              !summary.isThrows,
              let returnType = summary.returnTypeText,
              let element = FilterSubsetTemplate.arrayElement(of: returnType) else {
            return nil
        }
        // A bare `[element]` argument is `filter-subset`'s job — don't double up.
        let hasDirectHaystack = summary.parameters.contains { parameter in
            FilterSubsetTemplate.arrayElement(of: parameter.typeText) == element
        }
        guard !hasDirectHaystack else { return nil }

        let containers = summary.parameters.compactMap { shapesByName[bareTypeName($0.typeText)] }
        let receiver = summary.isStatic ? nil : summary.qualifiedContainingTypeName.flatMap { shapesByName[$0] }
        let typesInReach = summary.parameters.map(\.typeText)
            + (containers + [receiver].compactMap(\.self)).flatMap { $0.storedMembers.map(\.typeName) }
        guard typesInReach.filter({ holdsSeveral(element, $0) }).count == 1 else { return nil }

        for container in containers {
            for member in container.storedMembers
            where FilterSubsetTemplate.arrayElement(of: member.typeName) == element {
                return Match(
                    containerType: container.name, collectionMember: member.name, elementType: element
                )
            }
        }
        return nil
    }

    /// Whether a value of `type` may hold several `element`s: `[T]`, `[T]?`, `Set<T>`, `[K: T]`.
    /// A single `T` doesn't, and neither does a test on one, such as `(T) -> Bool` or `KeyPath<T, Int>`.
    private static func holdsSeveral(_ element: String, _ type: String) -> Bool {
        if FilterSubsetTemplate.arrayElement(of: type) == element { return true }
        let words = type.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }.map(String.init)
        let isCriterion = type.contains("->") || words.contains { word in
            ["KeyPath", "Predicate", "Comparator", "SortDescriptor"].contains { word.hasSuffix($0) }
        }
        let name = element.hasPrefix("any ") ? String(element.dropFirst(4)) : element
        let single = type.trimmingCharacters(in: CharacterSet(charactersIn: "?!()"))
        return !isCriterion && ![element, name].contains(single) && words.contains(name)
    }

    static func makeConstraint(match: Match) -> Constraint<FunctionSummary> {
        Constraint<FunctionSummary>(
            templateName: "selection-subset",
            appliesTo: { _ in true },
            signals: { _ in Self.signals(match: match) },
            evidence: { [$0.inferenceEvidence] },
            identity: { summary in
                SuggestionIdentity(
                    canonicalInput: "selection-subset|" + IdempotenceTemplate.canonicalSignature(of: summary)
                )
            },
            carrier: { _ in match.containerType },
            carrierType: { _ in match.containerType },
            caveats: { _ in Self.makeCaveats(match: match) },
            match: { _ in .selectionSubset(match) }
        )
    }

    static func signals(match: Match) -> [Signal] {
        // Possible-tier on SCORE (20 + 15 = 35) but role-entailed, the same posture as
        // `filter-subset`: it reaches a default run through the role-entailed path,
        // not through `--include-possible`.
        [
            Signal(
                kind: .orderedCodomainSignature,
                weight: 20,
                detail: "Selection shape: (…, \(match.containerType)) -> [\(match.elementType)] "
                    + "— selects from `\(match.containerType).\(match.collectionMember)`"
            ),
            Signal(
                kind: .exactNameMatch,
                weight: 15,
                detail: "Curated selection verb match — it selects, so it owes "
                    + "`result ⊆ \(match.containerType).\(match.collectionMember)`"
            ),
        ]
    }

    static func bareTypeName(_ type: String) -> String {
        var bare = type
        if bare.hasSuffix("?") { bare = String(bare.dropLast()) }
        return bare
    }

    private static func hasSelectionName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        guard curatedVerbPrefixes.contains(where: { lowered.hasPrefix($0) }) else { return false }
        return !FilterSubsetTemplate.nameAnnouncesASecondOperation(name)
    }

    static func makeCaveats(match: Match) -> [String] {
        [
            "THE LAW IS `Set(result) ⊆ Set(\(match.containerType).\(match.collectionMember))` — a "
                + "selection returns only elements the container already held. A `select`/`layer`/… "
                + "that maps, appends, or reads elsewhere returns one that was never in the container, "
                + "and this law rejects exactly that.",
            "THE NAME IS WHAT OWES THIS, not the shape. A `(X, \(match.containerType)) -> "
                + "[\(match.elementType)]` that TRANSFORMS the members has the same shape and no such "
                + "obligation — subset is owed here because the name asserts SELECTION. If this "
                + "function nevertheless derives what it returns, that is a finding about the NAME.",
            "The element type must be Equatable (or Hashable) for the membership check to compile; "
                + "this tool does not verify conformance — confirm before applying.",
        ]
    }
}
