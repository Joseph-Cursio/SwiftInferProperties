import Foundation
import PropertyLawCore
import SwiftInferCore

/// **Do not write a stub whose law compares results with `==` over a project type nothing makes
/// `Equatable`.**
///
/// ```swift
/// // private func fallbackLayout(_ graph: LayoutGraph) -> LayoutGraph   — struct, no conformance
/// property: { (value: LayoutGraph) in fallbackLayout(fallbackLayout(value)) == fallbackLayout(value) }
/// // error: referencing operator function '==' on 'Equatable' requires that 'LayoutGraph' conform to 'Equatable'
/// ```
///
/// ## Why this gate did not already exist
///
/// `UnverifiableCause.carrierNotEquatable` has existed since `inverse-pair-identity-element-composers-scope.md`
/// shipped it — **in the VERIFY path only** (`VerifyCommand+TemplateDispatch`). The accept path,
/// which is what writes these stubs, had no equivalent, so a law needing `==` over a carrier with
/// no `==` was written and handed to the compiler. `UnorderedCarrierGate` is the same rule for
/// `Comparable` and `monotonicity`; this is its `Equatable` half, which was missing.
///
/// Measured on `SwiftUMLStudio`: `DagreLayoutEngine.fallbackLayout` was one of the two rows the
/// widening rule freed into a further error rather than into a compile — **invisible until access
/// stopped hiding it**, #499's mechanism at a fifth site.
///
/// ## It declines only on positive evidence, and `Equatable` is NOT inferred from members
///
/// A type is declined when it is a **scanned project type** and no chain of its inheritance
/// clauses reaches `Equatable` or a protocol refining it. A type the scan never saw is left alone,
/// because *not in the index* is not *not Equatable* — the `EquatableResolver` posture of
/// `.unknown` rather than `.notEquatable`, which CLAUDE.md records as the reason that component
/// could not carry this.
///
/// ⚠ **Swift synthesises `Equatable` only where it is DECLARED** — with one exception. A struct
/// whose every member is `Equatable` is not itself `Equatable` until it says so, so there is no
/// member walk here and adding one would make the gate wrong in the direction that costs laws.
/// **The exception is an enum with at least one case, none of which carries a payload**, which
/// Swift makes `Equatable` and `Hashable` without being asked — a caseless enum gets no `==`, and why it is
/// let through anyway is in `UnequatableResultGate.isImplicitlyEquatable`.
///
/// ## A nested type is declined only when nothing can make it `Equatable`
///
/// This gate used to look `Item` up where the scan has `Outer.Item`, so it judged no nested type by its
/// short name. Those tests were all written, and many of them compile although no clause of the scan says
/// `Equatable`: the clause names a protocol of another module, or `==` is written by hand. So a nested type
/// is let through on the grounds that `UnequatableResultGate` lists.
///
/// ## `discover` asks it too
///
/// `discover` doesn't suggest such a law in the first place (#819): see
/// `Discover.vetoingIncomparableResults(_:artifacts:setup:)`. It asks for `proofOnly`, so what it leaves out, this
/// gate would have turned down.
enum UnequatableCarrierGate {

    /// `Equatable` and the standard protocols that refine it.
    ///
    /// `Hashable` and `Comparable` both refine `Equatable`, so either is enough. The numeric and
    /// string protocols are listed for the same reason `UnorderedCarrierGate` lists them: a type
    /// whose inheritance clause names one has `==`.
    static let equatableRefiners: Set<String> = [
        "Equatable", "Hashable", "Comparable", "Strideable",
        "BinaryInteger", "FixedWidthInteger", "SignedInteger", "UnsignedInteger",
        "FloatingPoint", "BinaryFloatingPoint", "StringProtocol", "Real",
        "CaseIterable", "RawRepresentable", "Error", "OptionSet", "SetAlgebra",
    ]

    /// Templates whose emitted law states itself with `==` over the subject's own type.
    ///
    /// Listed rather than inferred: *does the stub text contain `==`* is a text check over
    /// generated code, and an arm comparing something OTHER than the carrier — `predicate` returns
    /// `Bool`, whatever it takes — must not be gated on the carrier's equality.
    static let armsComparingTheCarrier: Set<String> = [
        "idempotence", "involution", "normal-form"
    ]

    /// More such templates. No type was judged for them before, so a top-level one is let through on the same
    /// grounds as a nested one. `role-closure` has no writer: it is here for `discover`.
    static let armsAlsoComparingTheCarrier: Set<String> = [
        "commutativity", "associativity", "identity-element", "inverse-pair", "round-trip", "binary-idempotence",
        "role-closure",
    ]

    /// It compares the two copies of the receiver, with the same benefit of the doubt.
    private static let dualStyle = "dual-style-consistency"

    /// The type without `==`, by its full name, and why no stub can be written for it.
    typealias Decline = (type: String, reason: String)

    static func declineReason(
        for suggestion: Suggestion,
        typeShapesByName: [String: TypeShape],
        typeNames: ScannedTypeNames,
        equalityOutsideInheritance: Set<String> = [],
        proofOnly: Bool = false
    ) -> String? {
        decline(
            for: suggestion, typeShapesByName: typeShapesByName, typeNames: typeNames,
            equalityOutsideInheritance: equalityOutsideInheritance, proofOnly: proofOnly
        )?.reason
    }

    /// Why no stub can be written, or `nil` when the carrier may have `==`.
    ///
    /// Named parameters rather than a `Context`, as its two sibling gates are, so the rule is
    /// testable without building one.
    ///
    /// - Parameter proofOnly: give every type the benefit of the doubt, and not only those that were never judged
    ///   before. Also a name that may mean another type where the function is: a test, which is what the gate is asked
    ///   about otherwise, doesn't say it there.
    static func decline(
        for suggestion: Suggestion,
        typeShapesByName: [String: TypeShape],
        typeNames: ScannedTypeNames,
        equalityOutsideInheritance: Set<String> = [],
        proofOnly: Bool = false
    ) -> Decline? {
        guard let evidence = suggestion.evidence.first,
              let carrier = comparedType(of: suggestion, evidence: evidence)
        else { return nil }
        let isErased = erasedResult(of: suggestion, evidence: evidence) != nil
        let isParameter = !isErased && !comparesReceiver(suggestion, evidence: evidence)
            && InteractiveTriage.paramType(from: evidence.signature) != nil
        let wasAlwaysJudged = armsComparingTheCarrier.contains(suggestion.templateName) && isParameter
        func lacksEquality(_ name: String) -> Bool {
            guard !proofOnly || !typeNames.mayMeanAnother(name, in: .init(of: evidence)),
                  typeNames.isDeclared(name, seenFrom: evidence.location.file),
                  typeShapesByName[name].map(UnequatableResultGate.isImplicitlyEquatable) != true
            else { return false }
            switch typeNames.conformance(
                of: name, to: equatableRefiners, unrelated: UnequatableResultGate.knownNotEquatable,
                unclear: equalityOutsideInheritance
            ) {
            case .conforms:
                return false

            case .unknown:
                return wasAlwaysJudged && !proofOnly && !name.contains(".") && name == strippedName(carrier)

            case .doesNot:
                return true
            }
        }
        // `[Item]` and `Item?` have `==` only if `Item` has, and an alias for one if what it stands for has. A
        // `Result<Item, Never>` may be a type of the project's own.
        let compared = typeNames.fullName(of: carrier, in: .init(of: evidence))
        guard let unequatable = comparedNames(in: compared).first(where: lacksEquality) else { return nil }
        let role = isErased ? "gives" : isParameter ? "takes" : "is a method of"
        let type = unequatable == strippedName(carrier) ? carrier : "\(carrier), and with it \(unequatable)"
        let reason = "\(evidence.displayName) \(role) \(type), which no scanned declaration makes "
            + "Equatable, and '\(suggestion.templateName)' compares its results with `==`"
        return (unequatable, reason)
    }

    /// The types whose own `==` comparing two values of `type`, a full name, needs.
    static func comparedNames(in type: String) -> [String] {
        UnequatableResultGate.operandTypeNames(in: type, lookingThrough: []).map(strippedName)
    }

    /// The type whose values the law compares, or `nil` for a law that this gate doesn't judge.
    ///
    /// Nor for one read in a test: the test compares the same values with `==`, and it compiles. A test that
    /// only confirms a law doesn't count, because it is matched by the function's bare name.
    static func comparedType(of suggestion: Suggestion, evidence: Evidence) -> String? {
        if suggestion.liftedOrigin != nil { return nil }
        guard suggestion.templateName == dualStyle
            || armsComparingTheCarrier.union(armsAlsoComparingTheCarrier).contains(suggestion.templateName)
        else { return nil }
        if comparesReceiver(suggestion, evidence: evidence) {
            return evidence.qualifiedTypeName ?? suggestion.carrier
        }
        return erasedResult(of: suggestion, evidence: evidence) ?? InteractiveTriage.carrierType(for: evidence)
    }

    /// The type that a method of a protocol gives, where that is another type: `Syntax`, for
    /// `SyntaxProtocol.formatted(using: BasicFormat) -> Syntax`. What it takes only configures it. See
    /// `IdempotenceTemplate.erasedSelfFormSignal(for:inheritedTypesByName:)`.
    private static func erasedResult(of suggestion: Suggestion, evidence: Evidence) -> String? {
        guard suggestion.templateName == "idempotence", evidence.isInstanceMethod, !evidence.isMutatingMethod,
              let owner = evidence.qualifiedTypeName,
              let result = InteractiveTriage.returnType(from: evidence.signature)
        else { return nil }
        let given = strippedName(InteractiveTriage.qualifiedAsDeclaringType(result, in: evidence))
        let taken = strippedName(InteractiveTriage.carrierType(for: evidence) ?? owner)
        // `T? -> T` compares the `T`s too.
        return result == "Self" || taken == given || taken == given + "?" ? nil : result
    }

    /// Whether the law compares the values that the method was called on. So it does for a mutating method that
    /// returns nothing, whatever it takes.
    private static func comparesReceiver(_ suggestion: Suggestion, evidence: Evidence) -> Bool {
        suggestion.templateName == dualStyle
            || evidence.isMutatingMethod && evidence.signature.contains("-> Void")
    }

    private static func strippedName(_ type: String) -> String {
        ProtocolCoverageMap.strippingGenericParameters(type.trimmingCharacters(in: .whitespaces))
    }
}
