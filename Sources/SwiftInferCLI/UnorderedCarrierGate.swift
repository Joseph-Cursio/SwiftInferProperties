import Foundation
import SwiftInferCore

/// **Do not write a `monotonicity` stub over a project type nothing makes `Comparable`.**
///
/// The stub draws two values and sorts them with `<` so the law can read `f(lo) <= f(hi)`. Over
/// a type with no ordering there is no law to state, and the file cannot compile:
///
/// ```swift
/// // public func area(_ shape: Shape) -> Double      — `enum Shape`, not Comparable
/// return lhs < rhs ? (lhs, rhs) : (rhs, lhs)
/// // error: referencing operator function '<' on 'Comparable' requires that 'Shape' conform to 'Comparable'
/// ```
///
/// Measured on the 2026-09-19 corpus funnel re-run: `Shape` (pbt-book), `CIRunResult`
/// (SwiftAssist) and `CloneClass` (SwiftCloneDetector) each emitted one. Collections and tuples
/// are declined by their spelling in `FloatingPointEquatableTypes.isOrderableCarrier`; this gate
/// is the half that needs conformances, which is why it reads the index rather than the text.
///
/// ## It declines only on positive evidence
///
/// One unscanned family is declined by name: SwiftSyntax nodes, which are never `Comparable`.
///
/// A type is declined when it is a **scanned project type** and no chain of its inheritance
/// clauses — across every scanned file, extensions included — reaches `Comparable` or a
/// protocol refining it. A type the scan never saw (a framework type, a dependency's type) is
/// left alone, because *not in the index* is not *not Comparable*; that is the
/// `EquatableResolver` posture of `.unknown` rather than `.notEquatable`.
///
/// ⚠ **A raw type is not a conformance.** `enum Level: Int` lists `Int` in its inheritance
/// clause and is not `Comparable` — only a declared `Comparable` synthesises `<` for an enum. So
/// the walk steps through scanned names only, never into a stdlib concrete type's conformances.
enum UnorderedCarrierGate {

    /// `Comparable` and the standard protocols that refine it. `Real` is swift-numerics', listed
    /// because it is the one dependency protocol this toolchain's corpora are known to adopt.
    static let comparableRefiners: Set<String> = [
        "Comparable", "Strideable",
        "BinaryInteger", "FixedWidthInteger", "SignedInteger", "UnsignedInteger",
        "FloatingPoint", "BinaryFloatingPoint", "StringProtocol", "Real", "InstantProtocol", "DurationProtocol",
    ]

    /// Standard protocols that do not make a type `Comparable`.
    static let knownNotComparable = UnequatableResultGate.knownNotEquatable
        .union(UnequatableCarrierGate.equatableRefiners.subtracting(comparableRefiners))

    /// Why no `monotonicity` stub can be written, or `nil` when the carrier may be ordered.
    ///
    /// Named parameters rather than a `Context`, as `GenericSubjectGate.declineReason` is, so the
    /// rule is testable without building one.
    static func declineReason(
        for suggestion: Suggestion,
        typeNames: ScannedTypeNames
    ) -> String? {
        guard suggestion.templateName == "monotonicity",
              let evidence = suggestion.evidence.first,
              let carrier = InteractiveTriage.paramType(from: evidence.signature)
        else { return nil }
        let name = ProtocolCoverageMap.strippingGenericParameters(carrier)
        let isScanned = typeNames.isDeclared(name)
        // A SwiftSyntax node is the one unscanned family whose answer is known: no node type is
        // `Comparable`. The 2026-09-24 census set aside 11 stubs over `Syntax`, `MemberBlockSyntax`
        // and `…DeclSyntax`, all "is this count monotonic in the node" — a law with no order to
        // state. `ProxyConstruction` already recognises the family by name.
        if !isScanned, ProxyConstruction.isParserConstructed(name) {
            return "\(evidence.displayName) takes \(carrier), a SwiftSyntax node, which is never "
                + "Comparable, and 'monotonicity' orders its drawn pair with `<`"
        }
        guard isScanned else { return nil }
        // A nested type is let through when the scan can't tell. See `UnequatableCarrierGate`.
        switch typeNames.conformance(of: name, to: comparableRefiners, unrelated: knownNotComparable) {
        case .conforms:
            return nil

        case .unknown where name.contains("."):
            return nil

        case .unknown, .doesNot:
            break
        }
        return "\(evidence.displayName) takes \(carrier), which no scanned declaration makes "
            + "Comparable, and 'monotonicity' orders its drawn pair with `<`"
    }
}
