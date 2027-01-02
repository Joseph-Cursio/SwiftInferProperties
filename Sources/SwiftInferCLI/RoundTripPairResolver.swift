import SwiftInferCore

/// V1.42.C.6 — resolves the inverse-side function name + the verifier
/// call expressions for a round-trip `SemanticIndexEntry`.
///
/// **Where the second half comes from.** The index keeps its name
/// (`secondaryFunctionName`) and its type (`secondaryOwner`), and both are
/// used as recorded. v1.42 had neither, so it shipped a **curated lookup
/// table**: a small set of well-known round-trip pairs (Complex's `exp/log`,
/// `cos/acos`, `sin/asin`, `tan/atan` plus their hyperbolic siblings). It
/// still answers for a row old enough to have no second name.
///
/// **Carrier scope.** v1.42 supports `Complex<Double>` only. The pair
/// list keys on the *bare* function name (e.g. `"exp(_:)"`); the
/// emitter prepends `Complex.` for the qualified call expression
/// since the carrier type `Complex<Double>` resolves to the
/// `Complex` static method namespace (the `<Double>` argument is
/// inferred from the call site).
public enum RoundTripPairResolver {

    /// Curated round-trip pair. Both directions are entered
    /// independently (`exp/log` and `log/exp`) so the resolver can
    /// look up either side as the forward.
    public struct Pair: Equatable, Sendable {
        public let forwardName: String
        public let inverseName: String
    }

    /// V1.42 curated set + V1.45.D hyperbolic expansion. 7
    /// bidirectional pairs = 14 entries. Cycle-41 findings (`docs/
    /// calibration-cycle-41-findings.md`) flagged the hyperbolic
    /// pairs as low-effort high-coverage additions — picks #4
    /// (`sinh/asinh`) and #5 (`tanh/atanh`) on the cycle-27 corpus
    /// land in-scope after this expansion.
    public static let curated: [Pair] = [
        Pair(forwardName: "exp(_:)", inverseName: "log(_:)"),
        Pair(forwardName: "log(_:)", inverseName: "exp(_:)"),
        Pair(forwardName: "cos(_:)", inverseName: "acos(_:)"),
        Pair(forwardName: "acos(_:)", inverseName: "cos(_:)"),
        Pair(forwardName: "sin(_:)", inverseName: "asin(_:)"),
        Pair(forwardName: "asin(_:)", inverseName: "sin(_:)"),
        Pair(forwardName: "tan(_:)", inverseName: "atan(_:)"),
        Pair(forwardName: "atan(_:)", inverseName: "tan(_:)"),
        // V1.45.D hyperbolic additions.
        Pair(forwardName: "sinh(_:)", inverseName: "asinh(_:)"),
        Pair(forwardName: "asinh(_:)", inverseName: "sinh(_:)"),
        Pair(forwardName: "cosh(_:)", inverseName: "acosh(_:)"),
        Pair(forwardName: "acosh(_:)", inverseName: "cosh(_:)"),
        Pair(forwardName: "tanh(_:)", inverseName: "atanh(_:)"),
        Pair(forwardName: "atanh(_:)", inverseName: "tanh(_:)"),
    ]

    /// Resolution result. Carries the inverse name + the qualified
    /// call expressions the C.2 emitter consumes.
    public struct Resolved: Equatable, Sendable {
        public let forwardCall: String
        public let inverseCall: String

        public init(forwardCall: String, inverseCall: String) {
            self.forwardCall = forwardCall
            self.inverseCall = inverseCall
        }
    }

    /// Resolve the pair for a `SemanticIndexEntry`. Errors:
    ///   - `.unsupportedTemplate` if `entry.templateName` is not
    ///     `"round-trip"` (v1.42 only verifies round-trip suggestions).
    ///   - `.unsupportedCarrier` if `entry.typeName` is not in
    ///     `RoundTripStubEmitter.supportedCarriers` — v1.42 supports
    ///     `Complex<Double>` only.
    ///   - `.unsupportedPair` if the entry names no second function and
    ///     `entry.primaryFunctionName` is not in the curated list.
    ///   - `.staleIndexEntry` if it names one and not the type it is on.
    public static func resolve(_ entry: SemanticIndexEntry) throws -> Resolved {
        guard entry.templateName == "round-trip" else {
            throw VerifyError.unsupportedTemplate(
                template: entry.templateName,
                expected: ["round-trip"]
            )
        }
        let carrier = entry.typeName ?? "(none)"
        guard RoundTripStubEmitter.supportedCarriers.contains(carrier) else {
            throw VerifyError.unsupportedCarrier(
                carrier: carrier,
                expected: RoundTripStubEmitter.supportedCarriers
            )
        }
        let typeQualifier = bareTypeName(from: carrier)
        return Resolved(
            forwardCall: reference(to: entry.primaryFunctionName, on: typeQualifier),
            inverseCall: reference(
                to: try inverseName(for: entry),
                on: try secondQualifier(for: entry, firstQualifier: typeQualifier)
            )
        )
    }

    /// A function of one argument, as something that can be applied to it: `Codec.encode`, or
    /// `Codec.decode(legacy:)` where the argument has a label.
    ///
    /// The label is part of the name. Without it `Codec.decode(legacy:)` was run as the
    /// `Codec.decode(_:)` beside it, and a false rule was said to hold (#875).
    static func reference(to functionName: String, on typeQualifier: String) -> String {
        let bareName = stripParameterLabels(functionName)
        let reference = CallExpressionShape.render(typeQualifier: typeQualifier, bareFunctionName: bareName)
        let labels = SwiftInferCommand.Verify.argumentLabels(from: functionName)
        guard labels.count == 1, labels[0] != "_", !CallExpressionShape.isOperatorName(bareName) else {
            return reference
        }
        return "\(reference)(\(labels[0]):)"
    }

    /// The name of the round trip's second function: the one the suggestion pairs with the first.
    ///
    /// Until #875 the curated table was asked first, so `exp` was always undone by `log`, whatever
    /// the suggestion said. It now answers only for a row from before the index kept the second name
    /// (v1.49), and only for the number types it was written about.
    static func inverseName(for entry: SemanticIndexEntry) throws -> String {
        if let secondary = entry.secondaryFunctionName { return secondary }
        let carrier = GenericBindingResolver.bound(entry.typeName ?? "(none)")
        guard RoundTripStubEmitter.supportedCarriers.contains(carrier),
              let pair = curated.first(where: { $0.forwardName == entry.primaryFunctionName }) else {
            throw VerifyError.unsupportedPair(
                forward: entry.primaryFunctionName,
                supported: curated.map(\.forwardName)
            )
        }
        return pair.inverseName
    }

    /// The type to call the second function on, spelled as `CallExpressionShape` takes it.
    ///
    /// A row that names the function and not its type is refused. Calling it on the first type is a
    /// guess, and where that type has a function of the same name the guess compiles, runs, and can
    /// report a false rule as holding (#875).
    static func secondQualifier(for entry: SemanticIndexEntry, firstQualifier: String) throws -> String {
        guard let secondary = entry.secondaryFunctionName else { return firstQualifier }
        guard let owner = entry.secondaryOwner else {
            throw VerifyError.staleIndexEntry(
                template: entry.templateName,
                primary: entry.primaryFunctionName,
                reason: "it does not record which type declares '\(secondary)' "
                    + "(`secondaryOwner`, added 2027-01-01)"
            )
        }
        return owner.qualifiedTypeName.map(bareTypeName) ?? "(none)"
    }

    /// `"Complex<Double>"` → `"Complex"`. Strips the generic argument
    /// so the static-method call shape is `Complex.exp(value)`
    /// (Swift infers `<Double>` from the argument's type).
    static func bareTypeName(from typeName: String) -> String {
        if let openAngle = typeName.firstIndex(of: "<") {
            return String(typeName[..<openAngle])
        }
        return typeName
    }

    /// `"exp(_:)"` → `"exp"`. The C.2 stub appends `(value)` /
    /// `(forwardResult)` itself, so we drop the parameter-label
    /// suffix from the curated entry.
    static func stripParameterLabels(_ functionName: String) -> String {
        if let openParen = functionName.firstIndex(of: "(") {
            return String(functionName[..<openParen])
        }
        return functionName
    }
}
