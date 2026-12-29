import SwiftInferCore

/// TestLifter M3.1 — type recovery + promotion in one pass; widened
/// in M4.2 with a setup-region annotation tier.
///
/// Looks up each lifted suggestion's callee name(s) in a
/// `[FunctionSummary]` index (the same index `TemplateEngine`
/// consumes via `TypeShapeBuilder.shapes(from:)`) and derives the
/// `(typeName, returnType)` pair to feed into
/// `LiftedSuggestion.toSuggestion(typeName:returnType:origin:)`.
///
/// **Three-tier recovery ladder (M4.2):**
/// 1. **FunctionSummary match.** Strict callee-name lookup against the
///    production-side scanner index. When matched, parameter / return /
///    receiver types come from the summary directly.
/// 2. **Setup-region annotation.** When the FunctionSummary tier
///    misses, look up the *binding name* the detection referred to
///    (round-trip's `inputBindingName`, idempotence's
///    `inputBindingName`, commutativity's `leftArgName`/`rightArgName`)
///    in a `[bindingName: typeName]` map produced by
///    `SetupRegionTypeAnnotationScanner.annotations(in: slice)`. The
///    map covers `let x: T = ...` typed bindings + `let x = T(...)`
///    bare-constructor bindings. M4.2 plan default — strict FunctionSummary
///    is preferred, annotation is the fallback.
/// 3. **`nil` → `?`-sentinel evidence.** When neither tier matches,
///    promotion synthesizes `?` sentinel evidence and the downstream
///    `GeneratorSelection` pass (M3.2 in `Discover+Pipeline`) leaves
///    the generator at `.notYetComputed`, which the M3.3 accept-flow
///    renders as `.todo<?>()`. M4.3's `MockGeneratorSynthesizer`
///    extends this last rung with mock-inferred `Gen<T>` synthesis
///    when the type's construction record meets the §13 ≥3-site
///    threshold.
///
/// **Per-pattern type derivation:**
/// - **Idempotence** (`f: (T) -> T`):
///   - Free / static `f`: `typeName = parameters[0].typeText`
///   - Instance method on `T` with no args (`a.normalize()`):
///     `typeName = containingTypeName`
/// - **Commutativity** (`f: (T, T) -> T`):
///   - Free / static `f`: `typeName = parameters[0].typeText`
///   - Instance method on `T` with one arg (`a.merge(b)`):
///     `typeName = containingTypeName`
/// - **Round-trip** (`forward: (T) -> U`, `backward: (U) -> T`):
///   - Forward must be a one-arg unary function. `typeName = forward.
///     parameters[0].typeText` (or `containingTypeName` for the
///     instance-method `a.encode()` shape), `returnType = forward.
///     returnTypeText`. Backward's signature is the inverse —
///     `LiftedSuggestion.toSuggestion(...)` synthesizes that from
///     `(typeName, returnType)` swap.
///
/// **Receiver-type recovery via `containingTypeName`** — no detector
/// extension needed. The plan note about extending `DetectedX` with a
/// `receiverTypeName` field was over-eager: `FunctionSummary` already
/// carries the containing type name for instance methods, so a single
/// FunctionSummary lookup recovers both free-function param types and
/// instance-method receiver types from the same source. Detection
/// stays purely syntactic per its M1+M2 contract.
public enum LiftedSuggestionRecovery {

    /// Promote `lifted` to a `Suggestion`, recovering callee types from
    /// `summariesByName` (a name → first-match `FunctionSummary` map),
    /// falling back to `setupAnnotations` (M4.2's binding-name → typeName
    /// map produced by `SetupRegionTypeAnnotationScanner`) when the
    /// FunctionSummary lookup misses. Returns the promoted Suggestion
    /// regardless of whether recovery succeeded — when neither tier
    /// matches, `?`-sentinel evidence + `.notYetComputed` generator
    /// metadata flow through.
    ///
    /// - Parameters:
    ///   - lifted: The TestLifter-side detection record.
    ///   - summariesByName: First-match index by `FunctionSummary.name`.
    ///     Multiple summaries with the same name (overloads, methods on
    ///     different types) collide; the map's value is whichever
    ///     `summariesByName.merge` policy the caller chose. The
    ///     `Discover+Pipeline` builder (M3.2) keeps the first occurrence
    ///     because TestLifter's callee-name match is itself ambiguous —
    ///     we can't tell which overload the test body referred to
    ///     without semantic resolution, so the conservative choice is
    ///     to recover *some* type rather than no type.
    ///   - setupAnnotations: M4.2 second-tier fallback — the per-test-method
    ///     `[bindingName: typeName]` map from
    ///     `SetupRegionTypeAnnotationScanner.annotations(in:)`. Consulted
    ///     only when FunctionSummary lookup fails. Defaulted empty for
    ///     callers that don't compute the map (unit tests with hand-built
    ///     LiftedSuggestions).
    ///   - literalTypes: The types of the values that the test sets to a literal. They tell only what a method is
    ///     called on: a law over `let x = 3` has no type of its own otherwise, and its file says so.
    ///   - callees: Finds the function that the test's call means. When it does, that function's own row
    ///     is the evidence, with its owner, labels and effects, and its types win over a first match.
    ///   - origin: Optional override for the originating test method's
    ///     `LiftedOrigin`. Defaults to `lifted.origin` (populated by
    ///     `TestLifter.discover` during the M3.2 plumbing pass); unit
    ///     tests with hand-built `LiftedSuggestion`s without origin can
    ///     pass an explicit value here.
    public static func recover(
        _ lifted: LiftedSuggestion,
        summariesByName: [String: FunctionSummary],
        setupAnnotations: [String: String] = [:],
        literalTypes: [String: String] = [:],
        callees: ScannedCallees = ScannedCallees(),
        origin: LiftedOrigin? = nil
    ) -> Suggestion {
        let calls = calls(
            in: lifted.pattern, callees: callees, setupAnnotations: setupAnnotations, literalTypes: literalTypes
        )
        var known = summariesByName
        // Reversed, so that of two functions with one name the first decides, as in `summariesByName`.
        for call in calls.reversed() where call.function != nil || call.operandType != nil && call.written != nil {
            // What the test says of its value is better than a function that the test doesn't call.
            known[call.name] = call.function
        }
        let (typeName, returnType) = recoverTypes(
            for: lifted.pattern,
            summariesByName: known,
            setupAnnotations: setupAnnotations
        )
        var suggestion = lifted.toSuggestion(
            typeName: typeName,
            returnType: returnType,
            origin: origin ?? lifted.origin
        )
        for (row, call) in zip(suggestion.evidence.indices, calls) {
            guard let function = call.function else { continue }
            suggestion.evidence[row] = function.inferenceEvidence.found(at: suggestion.evidence[row].location)
        }
        suggestion.unfoundCallee = calls.lazy.compactMap(\.unfoundText).first
        return suggestion
    }

    /// A call that a law makes, in the order of its evidence rows.
    private struct Call {
        let name: String
        let written: WrittenCall?
        let operandType: String?
        /// The functions that it can mean, as far as `callees` can tell.
        let candidates: [FunctionSummary]

        var function: FunctionSummary? { candidates.count == 1 ? candidates.first : nil }

        /// A free function may be the test's own, and its bare name is right. Any other call can't be written
        /// without its function, and of several free ones the first is only a guess.
        var unfoundText: String? {
            guard function == nil, let written else { return nil }
            let isGuess = operandType != nil && candidates.count > 1
            return written.base != .nothing || isGuess ? written.text : nil
        }
    }

    private static func calls(
        in pattern: DetectedPattern,
        callees: ScannedCallees,
        setupAnnotations: [String: String],
        literalTypes: [String: String]
    ) -> [Call] {
        func call(_ name: String, _ asWritten: WrittenCall?, operandType: String?) -> Call {
            var written = asWritten
            var receiverType = written?.receiverType
            switch written?.base {
            case .value(let text): receiverType = receiverType ?? setupAnnotations[text] ?? literalTypes[text]

            case .type(let text):
                // `let A = Matrix()` is a value, for all its capital letter.
                guard let type = setupAnnotations[text], let asWritten else { break }
                receiverType = type
                written = WrittenCall(base: .value(text), labels: asWritten.labels, text: asWritten.text)

            default: break
            }
            if receiverType == nil { written = written.map(callees.withoutModule) }
            let candidates = callees.candidates(
                named: name, called: written, operandType: operandType, receiverType: receiverType
            )
            return Call(name: name, written: written, operandType: operandType, candidates: candidates)
        }
        switch pattern {
        case .idempotence(let law):
            return [call(law.calleeName, law.call, operandType: setupAnnotations[law.inputBindingName])]

        case .commutativity(let law):
            let type = setupAnnotations[law.leftArgName] ?? setupAnnotations[law.rightArgName]
            return [call(law.calleeName, law.call, operandType: type)]

        case .roundTrip(let law):
            let forward = call(
                law.forwardCallee, law.forwardCall, operandType: setupAnnotations[law.inputBindingName]
            )
            let made = forward.function.flatMap(callees.resultType)
            return [forward, call(law.backwardCallee, law.backwardCall, operandType: made)]

        default:
            return []
        }
    }

    // MARK: - Per-pattern type recovery

    private static func recoverTypes(
        for pattern: DetectedPattern,
        summariesByName: [String: FunctionSummary],
        setupAnnotations: [String: String]
    ) -> (typeName: String?, returnType: String?) {
        switch pattern {
        case .roundTrip(let detection):
            return recoverRoundTrip(
                detection: detection,
                summariesByName: summariesByName,
                setupAnnotations: setupAnnotations
            )

        case .referenceEquivalence(let detection):
            // The subject is the corpus function; the reference is often a
            // stdlib call with no summary to recover from.
            let summary = summariesByName[detection.subjectCallee]
            return (
                summary?.containingTypeName,
                summary?.returnTypeText ?? setupAnnotations[detection.sharedInput]
            )

        case .idempotence(let detection):
            return recoverIdempotence(
                detection: detection,
                summariesByName: summariesByName,
                setupAnnotations: setupAnnotations
            )

        case .commutativity(let detection):
            return recoverCommutativity(
                detection: detection,
                summariesByName: summariesByName,
                setupAnnotations: setupAnnotations
            )

        case .monotonicity, .countInvariance, .reduceEquivalence:
            // M5.0 lands the enum cases + factories; per-pattern
            // type-recovery rules (codomain vs domain split for
            // monotonicity, collection-type for countInvariance,
            // accumulator-type for reduceEquivalence) land in M5.5
            // alongside the discover-loop fan-out. Until then these
            // patterns aren't constructed by `TestLifter.discover` so
            // this branch is dormant.
            return (nil, nil)

        case .equivalenceClass(let hint):
            // M11.2 — the predicate equivalence-class hint already
            // carries the `argTypeName` resolved by the M11.1 detector
            // (from the predicate's `FunctionSummary.parameters[0].typeText`,
            // or `"T"` when the production-side scan didn't find the
            // predicate). The `returnType` is `Bool` — every
            // equivalence-class predicate is unary returning Bool.
            return (hint.argTypeName, "Bool")

        case .nClassEquivalenceClass(let hint):
            // M13.3 — N-class hint carries argTypeName + returnTypeName
            // already resolved by the M13.2 detector. Same posture as
            // the two-class case above.
            return (hint.argTypeName, hint.returnTypeName)

        case .consumerProducerChain(let hint):
            // M16.2 — comment-only advisory; carry the consumer's
            // first-arg type (which equals the chain's `domainTypeName`
            // by the M16.1 type-alignment criterion) so the promotion
            // adapter's evidence shape compiles. The accept-flow
            // doesn't materialize a generator for this surface — M10
            // owns generator overrides per the M16 plan §"M16
            // explicitly defers".
            return (hint.domainTypeName, nil)
        }
    }

    private static func recoverRoundTrip(
        detection: DetectedRoundTrip,
        summariesByName: [String: FunctionSummary],
        setupAnnotations: [String: String]
    ) -> (typeName: String?, returnType: String?) {
        let summaryTypes = roundTripTypes(
            forward: detection.forwardCallee,
            summariesByName: summariesByName
        )
        if summaryTypes.typeName != nil {
            return summaryTypes
        }
        // Fallback: annotation lookup on the input binding name.
        // Round-trip carries no return-type info on the binding side
        // (the binding holds T, not U), so annotation-only recovery
        // returns (T, nil) — the promotion adapter synthesizes a
        // backward-side `?` sentinel for the return type and the
        // accept-flow renders `.todo` for the round-trip's U side.
        // The forward-side T is recoverable; that's M4.2's bar.
        if let annotated = setupAnnotations[detection.inputBindingName] {
            return (annotated, nil)
        }
        return (nil, nil)
    }

    private static func recoverIdempotence(
        detection: DetectedIdempotence,
        summariesByName: [String: FunctionSummary],
        setupAnnotations: [String: String]
    ) -> (typeName: String?, returnType: String?) {
        if let summaryType = unaryShapeType(for: detection.calleeName, summariesByName: summariesByName) {
            return (summaryType, summaryType)
        }
        if let annotated = setupAnnotations[detection.inputBindingName] {
            return (annotated, annotated)
        }
        return (nil, nil)
    }

    private static func recoverCommutativity(
        detection: DetectedCommutativity,
        summariesByName: [String: FunctionSummary],
        setupAnnotations: [String: String]
    ) -> (typeName: String?, returnType: String?) {
        if let summaryType = binaryShapeType(for: detection.calleeName, summariesByName: summariesByName) {
            return (summaryType, summaryType)
        }
        // For commutativity both operands share T. Try the leftArg
        // first; if that misses, try rightArg. Either annotation
        // hit recovers T.
        if let annotated = setupAnnotations[detection.leftArgName] {
            return (annotated, annotated)
        }
        if let annotated = setupAnnotations[detection.rightArgName] {
            return (annotated, annotated)
        }
        return (nil, nil)
    }

    /// Round-trip: forward callee carries `(T) -> U`. Recover both
    /// halves from the forward summary; the toSuggestion adapter
    /// synthesizes the backward signature `(U) -> T` by swapping.
    private static func roundTripTypes(
        forward: String,
        summariesByName: [String: FunctionSummary]
    ) -> (typeName: String?, returnType: String?) {
        guard let summary = summariesByName[forward] else {
            return (nil, nil)
        }
        if summary.containingTypeName != nil, summary.parameters.isEmpty {
            // Instance-method round-trip shape (`a.encode()` returning U).
            // Receiver is T; return is U.
            return (summary.containingTypeName, summary.returnTypeText)
        }
        if summary.parameters.count == 1 {
            return (summary.parameters[0].typeText, summary.returnTypeText)
        }
        return (nil, nil)
    }

    /// Idempotence shape: `(T) -> T`. Either free `func f(_ x: T) -> T`
    /// or instance `extension T { func f() -> T }`.
    private static func unaryShapeType(
        for calleeName: String,
        summariesByName: [String: FunctionSummary]
    ) -> String? {
        guard let summary = summariesByName[calleeName] else {
            return nil
        }
        if summary.containingTypeName != nil, summary.parameters.isEmpty {
            return summary.containingTypeName
        }
        if summary.parameters.count == 1 {
            return summary.parameters[0].typeText
        }
        return nil
    }

    /// Commutativity shape: `(T, T) -> T`. Either free
    /// `func f(_ a: T, _ b: T) -> T` or instance
    /// `extension T { func f(_ b: T) -> T }`.
    private static func binaryShapeType(
        for calleeName: String,
        summariesByName: [String: FunctionSummary]
    ) -> String? {
        guard let summary = summariesByName[calleeName] else {
            return nil
        }
        if summary.containingTypeName != nil, summary.parameters.count == 1 {
            return summary.containingTypeName
        }
        if summary.parameters.count == 2 {
            return summary.parameters[0].typeText
        }
        return nil
    }

    // MARK: - Index construction

    /// First-match index from `[FunctionSummary]` for callers that have
    /// a flat summary list (e.g. `FunctionScannerCorpus.summaries`).
    /// Overloads + methods sharing a name collide; the *first* summary
    /// in source order wins — see the rationale on `recover(_:summariesByName:origin:)`.
    public static func summariesByName(_ summaries: [FunctionSummary]) -> [String: FunctionSummary] {
        var map: [String: FunctionSummary] = [:]
        for summary in summaries where map[summary.name] == nil {
            map[summary.name] = summary
        }
        return map
    }
}
