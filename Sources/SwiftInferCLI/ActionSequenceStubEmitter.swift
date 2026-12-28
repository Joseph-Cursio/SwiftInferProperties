import SwiftInferCore

/// Minimal SipHash-style accumulator — just enough for deterministic
/// seed derivation from string identifiers. We can't use Swift's
/// built-in Hasher (its output is randomized per-process via
/// `Hasher.seedOverride`); we need byte-stable output across runs so
/// the verifier's seed is reproducible.
///
/// Tiny FNV-1a-shape mixer with an extra avalanche step. Not
/// cryptographic — that's fine; the seed only needs to be uniform
/// enough that Xoshiro's state isn't pathological.
private struct SipHasher {
    private var state: UInt64 = 0xCBF2_9CE4_8422_2325 // FNV offset basis

    mutating func combine(_ value: String) {
        for byte in value.utf8 {
            state ^= UInt64(byte)
            state &*= 0x0000_0100_0000_01B3 // FNV prime
        }
    }

    mutating func finalize() -> UInt64 {
        // xxhash avalanche step — borrowed from v1's
        // `RoundTripStubEmitter.spread`. Ensures high bits get mixed.
        var hash = state ^ (state >> 32)
        hash &*= 0xC2B2_AE3D_27D4_EB4F
        hash ^= hash >> 29
        hash &*= 0x1656_67B1_9E37_79F9
        return hash | 1 // Xoshiro state must not be all-zero.
    }
}

/// V2.0 M3.B / M4.D / M8.A / M8.D — emits the verifier `main.swift`
/// source for `swift-infer verify-interaction`. Runs N action
/// sequences, prints an outcome marker on the clean path. M4.D
/// embeds family-aware predicate checks; M8.A captures-and-discards
/// `Effect<A>` per PRD §16 #1; M8.D adds stderr per-sequence marker
/// + env-var-driven single-sequence replay (the shrinker primitive).
/// Traps + `precondition` violations → non-zero exit →
/// `.measuredDefaultFails`. Supported: all four `ReducerSignatureShape`
/// cases via free / static-call form. Rejected: `.tca` carrier
/// (closure-relative init is separate scope).
public enum ActionSequenceStubEmitter {

    /// Number of action sequences per verifier run. PRD §15 perf
    /// target: 1k sequences in <100ms; default 1024.
    public static let defaultSequenceCount = 1_024

    /// V2.0 M8.D.3 — upper bound on action-list length per
    /// generated sequence. Matches `Inputs.init`'s default; lifted
    /// to a public constant so the shrinker can use it without
    /// hard-coding the same number.
    public static let defaultLengthUpperBound = 16

    /// V2.0 — the file-scope type name minted into the stub for the
    /// `unknownActionIsNoOp` family: a fresh type conforming to the reducer's
    /// open Action alphabet that the reducer cannot recognise, so
    /// `reduce(s, probe)` must be a no-op. Shared by `assembleStub` (which
    /// declares it) and `makeUnknownActionCheck` (which applies it).
    public static let unknownActionProbeTypeName = "__UnknownActionProbe"

    /// Outcome marker the verifier prints on the clean path. M3.E.3's
    /// parser keys on this byte-stable string.
    public static let cleanOutcomeMarker = "INTERACTION-VERIFY-OUTCOME: bothPass"

    /// Prefix on every emitted invariant `precondition` message, so a trap can
    /// be attributed.
    ///
    /// **The problem it solves.** A `precondition` failure prints its message to
    /// stderr and exits non-zero, and ``InteractionVerifyOutcomeParser`` maps
    /// *any* non-zero exit to `.measuredDefaultFails`. But two very different
    /// things exit non-zero: this harness's own invariant check firing (the
    /// property is genuinely refuted) and the subject's code trapping for its own
    /// reasons — a precondition of its own, a force-unwrap, an index out of
    /// range. The second is not evidence about the invariant at all, and on a
    /// carrier whose methods legitimately carry preconditions it can be an
    /// artifact of an action sequence the generator had no reason to think was
    /// valid.
    ///
    /// A marker rather than the English ("… invariant violated") because the
    /// parser must not be matching prose that a subject could coincidentally
    /// print — same reasoning as ``cleanOutcomeMarker`` and
    /// ``traceCurrentSequenceMarker``, both of which are byte-stable on purpose.
    ///
    /// Deliberately **not** applied to the `outputDeterminism` misrouting guard
    /// in `makePerStepCheck`: that trap means the emitter was handed a family it
    /// does not verify, which is a harness bug, not a refutation. It should read
    /// as an unattributed trap, because that is what it is.
    public static let invariantViolationMarker = "INTERACTION-INVARIANT-VIOLATED:"

    /// Header marker (first non-blank line) — tests pin the format
    /// without depending on emit-time variables.
    public static let stubHeaderMarker = "// swift-infer verify-interaction stub (V2.0 M3.B)"

    /// V2.0 M8.D.1 — per-sequence stderr marker the stub writes
    /// before each generator step. Parser scans for the *last*
    /// occurrence on non-zero exit; stderr is unbuffered so it
    /// survives the trap that follows.
    public static let traceCurrentSequenceMarker = "TRACE-CURRENT-SEQ:"

    /// V2.0 M8.D.2 / M8.D.4 — env-var names the stub reads at
    /// start-up for single-sequence replay (the shrinker's
    /// re-invocation primitive). Public so the shrinker keys on
    /// the same names. The action slice is computed as
    /// `rawActions.dropFirst(suffixStart).prefix(prefixLength)` —
    /// nil defaults mean "no drop / no truncation."
    public static let pinSequenceEnvVar = "SWIFT_INFER_PIN_SEQUENCE"
    /// Env var for the replayed slice's action count: the `prefix(prefixLength)` in single-sequence replay.
    public static let pinPrefixLengthEnvVar = "SWIFT_INFER_PIN_PREFIX_LENGTH"
    /// Env var for how many leading actions replay drops: the `dropFirst(suffixStart)` in the slice.
    public static let pinSuffixStartEnvVar = "SWIFT_INFER_PIN_SUFFIX_START"

    // `Inputs` + `EmitError` are nested via extension in
    // ActionSequenceStubEmitter+Types.swift (M8.A split keeps the
    // type body under SwiftLint's `type_body_length` cap).

    /// V2.0 M3.B / M4.D — emit the verifier `main.swift` source.
    /// Throws if the candidate's signature shape or carrier kind isn't
    /// supported (M3.B), or if the supplied invariant's family isn't
    /// yet handled (M4.D).
    public static func emit(_ inputs: Inputs) throws -> String {
        try validate(inputs.candidate)
        if let invariant = inputs.invariant {
            validateInvariant(invariant.family)
        }
        let isTCA = inputs.candidate.carrierKind == .tca
        let isMobius = inputs.candidate.carrierKind == .mobius  // Mobius: extract Next.model
        let actionFirst = inputs.candidate.carrierKind == .reSwift  // ReSwift: reducer(action, state)
        let reducerCall = makeReducerCall(inputs.candidate)
        let stateInit = "\(inputs.candidate.stateTypeName)()"
        // Workplan Phase 4, reducer-path slice — an admitted async candidate
        // (clock-deterministic; the pipeline rejects the bare-async rest)
        // awaits every reducer call and runs from an async `main()`. Sync
        // candidates emit byte-identical output to the pre-slice form.
        let isAsync = inputs.candidate.isAsync
        let applyStep = makeApplyStep(
            shape: inputs.candidate.signatureShape,
            reducerCall: reducerCall,
            isTCA: isTCA,
            actionFirst: actionFirst,
            isMobius: isMobius,
            isAsync: isAsync
        )
        let perStepCheck = makePerStepCheck(
            invariant: inputs.invariant,
            shape: inputs.candidate.signatureShape,
            reducerCall: reducerCall,
            isTCA: isTCA,
            actionFirst: actionFirst,
            isMobius: isMobius,
            isAsync: isAsync
        )
        let postLoopCheck = { (witness: String?) in
            makePostLoopCheck(
                invariant: inputs.invariant,
                shape: inputs.candidate.signatureShape,
                reducerCall: reducerCall,
                isTCA: isTCA,
                actionFirst: actionFirst,
                isMobius: isMobius,
                isAsync: isAsync,
                witnessExpr: witness
            )
        }
        return assembleStub(
            inputs: inputs,
            stateInit: stateInit,
            applyStep: applyStep,
            checks: LoopChecks(
                perStep: perStepCheck,
                afterMinedTrace: postLoopCheck(idempotenceWitnessExpression(inputs)),
                afterSequence: overWitnesses(inputs, check: postLoopCheck)
            )
        )
    }

    /// V2.0 M4.D / M8.A — assemble the stub source. Extracted from
    /// `emit(_:)` to keep the outer function under SwiftLint's
    /// `function_body_length` cap as the per-step / post-loop
    /// check blocks landed. M8.A switched `applyStep` to `[String]`
    /// so effect-tuple shapes can render a two-line destructure-
    /// and-assign block at the right indent.
    private static func assembleStub(
        inputs: Inputs,
        stateInit: String,
        applyStep: [String],
        checks: LoopChecks
    ) -> String {
        var lines: [String] = [
            stubHeaderMarker,
            "// Reducer: \(inputs.candidate.qualifiedName)",
            "// Carrier: \(inputs.candidate.carrierKind.rawValue)",
            "// Signature: \(inputs.candidate.signatureDescription)",
        ]
        if let invariant = inputs.invariant {
            lines.append("// Invariant family: \(invariant.family.rawValue)")
            lines.append("// Predicate: \(invariant.predicate)")
        }
        lines.append("// DO NOT EDIT — regenerated on each `swift-infer verify-interaction` run.")
        lines.append("")
        let isTCA = inputs.candidate.carrierKind == .tca
        let isMobius = inputs.candidate.carrierKind == .mobius
        lines.append("import Foundation")
        // `.tca` / `.mobius` reducers are compiled INTO this target (direct
        // source inclusion) — no `import <userModule>` — but they need their
        // framework's types: `Reduce`/`Effect` (TCA) or `Next` (Mobius).
        if isTCA {
            lines.append("import ComposableArchitecture")
        } else if isMobius {
            lines.append("import MobiusCore")
        } else {
            lines.append("import \(inputs.userModuleName)")
        }
        lines.append("import PropertyBased")
        lines.append("import PropertyLawKit")
        lines.append("")
        lines.append(contentsOf: probeDeclarationLines(inputs))
        lines.append("@main")
        lines.append("struct InteractionVerifier {")
        // `@main` supports `static func main() async`; the marker appears
        // only for an async candidate, so all-sync verifiers stay
        // byte-identical to the pre-Phase-4 output (mirrors the ViewModel
        // slice's wrapper flip).
        let effectMarker = inputs.candidate.isAsync ? " async" : ""
        lines.append("    static func main()\(effectMarker) {")
        // M8.D.2 — env-var-driven single-sequence replay. nil
        // (env var unset) → full N-sequence loop (M8.D.1 posture).
        // Non-nil → skip-then-replay-one (the shrinker's primitive).
        lines.append("        let env = ProcessInfo.processInfo.environment")
        lines.append("        let pinSequence = env[\"\(pinSequenceEnvVar)\"].flatMap(Int.init)")
        lines.append("        let pinPrefix = env[\"\(pinPrefixLengthEnvVar)\"].flatMap(Int.init)")
        lines.append("        let pinSuffixStart = env[\"\(pinSuffixStartEnvVar)\"].flatMap(Int.init)")
        lines.append("        var rng = Xoshiro(seed: (\(seedTuple(for: inputs.candidate))))")
        // `var clean = 0` + mined-trace replay + random loop + outcome
        // marker — assembled in `+TraceMining.swift` to keep this function
        // and file under SwiftLint's caps.
        lines.append(contentsOf: mainLoopLines(
            inputs: inputs,
            stateInit: stateInit,
            applyStep: applyStep,
            checks: checks
        ))
        lines.append("    }")
        lines.append("}")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// V2.0 M8.D.2 — body of the per-sequence loop. Pulled to a helper
    /// so `assembleStub` stays under SwiftLint's `function_body_length`
    /// cap as the M8.D.1 stderr-marker write + M8.D.2 pin-sequence
    /// branches landed. Lines are pre-indented to 12 spaces (the
    /// `for sequenceIndex` block's interior depth).
    static func makeIterationBody(
        stateInit: String,
        applyStep: [String],
        perStepCheck: [String],
        postLoopCheck: [String]
    ) -> [String] {
        // M8.D.4: drop-prefix (suffixStart) applied first, then
        // drop-suffix (prefixLength). Both slicing operations are
        // bound-safe (`dropFirst(N)`: empty if N ≥ count; `.prefix(M)`:
        // up to M elements).
        var lines: [String] = [
            "            FileHandle.standardError.write(",
            "                Data(\"\(traceCurrentSequenceMarker) \\(sequenceIndex)\\n\".utf8)",
            "            )",
            "            let rawActions = generator.run(using: &rng)",
            "            if let pin = pinSequence, sequenceIndex != pin { continue }",
            "            let dropped = pinSuffixStart.map { Array(rawActions.dropFirst($0)) } "
                + "?? rawActions",
            "            let actions = pinPrefix.map { Array(dropped.prefix($0)) } ?? dropped",
            "            var state = \(stateInit)",
            "            for action in actions {",
        ]
        lines.append(contentsOf: applyStep.map { "                \($0)" })
        lines.append(contentsOf: perStepCheck.map { "                \($0)" })
        lines.append("            }")
        lines.append(contentsOf: postLoopCheck.map { "            \($0)" })
        lines.append("            clean += 1")
        lines.append("            if pinSequence != nil { break }")
        return lines
    }

    // `makePerStepCheck` / `makePostLoopCheck` / `makeIdempotenceCheck`
    // are nested via extension in ActionSequenceStubEmitter+FamilyChecks.swift.
    // `mainLoopLines` / `minedTraceReplayLines` (TestStore Trace Mining,
    // Slice 2) are nested via extension in ActionSequenceStubEmitter+TraceMining.swift.

    /// V2.0 M4.D / M5 / M6 — reject invariant families that don't
    /// have an emission path yet. Conservation + Idempotence ship
    /// V2.0 M4.D / M5 / M6 / M7 — all five interaction families now
    /// have an emission path. The error case stays for forward-
    /// compatibility (future PRD families would slot in here).
    private static func validateInvariant(_ family: InteractionInvariantFamily) {
        switch family {
        case .conservation, .idempotence, .cardinality,
             .referentialIntegrity, .biconditional, .determinism,
             .unknownActionIsNoOp:
            return

        // outputDeterminism is a convention-role (VIPER/MVP) property verified
        // by a dedicated harness (OutputDeterminismVerifierEmitter), never
        // through the reducer action-sequence emitter. It should be routed away
        // before reaching here; the FamilyChecks guard traps loudly if it isn't.
        case .outputDeterminism:
            return
        }
    }

    // MARK: - Internals

    /// Reject carriers the emitter can't emit a correct call for. `.reSwift`
    /// (reversed-arg call) + `.mobius` (`Next.model` extraction + MobiusCore
    /// dep) are supported. `.workflow` stays gated — its `apply` takes an
    /// `ApplyContext` with no public init, so the action can't be applied
    /// from a verifier. `.tca` needs a constructible Action.
    private static func validate(_ candidate: ReducerCandidate) throws {
        if candidate.carrierKind == .workflow {
            throw EmitError.unsupportedCarrier(candidate.carrierKind)
        }
        if candidate.carrierKind == .tca, constructibleCases(candidate).isEmpty {
            throw EmitError.tcaActionNotEnumerable(actionType: candidate.actionTypeName)
        }
    }

    // Phase B action-case constructibility (`constructibleCases`,
    // `compositionGenerator`, `excludedCaseNames`, `rawGenerator`,
    // `tcaActionGenLines`) lives in `+PayloadConstructibility.swift`.

    /// `<EnclosingType>.<functionName>` if the candidate has an
    /// enclosing type; just `<functionName>` for free functions.
    /// M3.0 assumes static-call posture for methods — instance-method
    /// dispatch (`<Type>().<functionName>(...)`) is deferred.
    ///
    /// A reducer with defaulted parameters becomes a closure over the two values every call site
    /// passes: `({ App.reduce(&$0, $1, log: false) })`.
    static func makeReducerCall(_ candidate: ReducerCandidate) -> String {
        let function = candidate.enclosingTypeName.map { "\($0).\(candidate.functionName)" } ?? candidate.functionName
        guard !candidate.defaultedArguments.isEmpty else { return function }
        let isInout = [.inoutStateActionReturnsVoid, .inoutStateActionReturnsEffect].contains(candidate.signatureShape)
        // Without its type, a ReSwift State would rather go to an overload that takes a non-optional one.
        let second = candidate.carrierKind == .reSwift ? "$1 as \(candidate.stateTypeName)?" : "$1"
        let values = zip([isInout ? "&$0" : "$0", second], candidate.leadingLabels).map(DefaultArgument.argument)
        let arguments = (values + candidate.defaultedArguments.map(\.typedText)).joined(separator: ", ")
        return "({ \(candidate.isAsync ? "await " : "")\(function)(\(arguments)) })"
    }

    /// The action-generator + (for TCA) reducer-instance setup lines,
    /// pre-indented to 8 spaces. Generic carriers enumerate via
    /// `forCaseIterable:`; `.tca` carriers use an explicit payload-free
    /// case list (real TCA Actions don't declare `CaseIterable`) and a
    /// `let reducer = T()` instance to drive `reduce(into:action:)`.
    /// Internal (not `private`) so `+UnknownAction`'s `generatorLines` can
    /// fall through to it for every non-open-alphabet family.
    static func makeGeneratorBlock(inputs: Inputs, isTCA: Bool) -> [String] {
        let length = "\(inputs.lengthLowerBound)...\(inputs.lengthUpperBound)"
        guard isTCA else {
            return [
                "        let generator = ActionSequenceFactory.actionSequence(",
                "            forCaseIterable: \(inputs.candidate.actionTypeName).self,",
                "            length: \(length)",
                "        )",
            ]
        }
        // Cycle 125 (Phase B) — relaxed generator over the constructible
        // case subset (payload-free + raw-payload); non-derivable cases are
        // skipped (disclosed as excluded by the pipeline).
        let reducerType = inputs.candidate.enclosingTypeName ?? inputs.candidate.actionTypeName
        var lines = tcaActionGenLines(inputs.candidate)
        lines.append("        let generator = ActionSequenceFactory.actionSequence(")
        lines.append("            from: actionGen,")
        lines.append("            length: \(length)")
        lines.append("        )")
        lines.append("        let reducer = \(reducerType)()")
        return lines
    }

    /// Derive a deterministic Xoshiro256** seed from the candidate's
    /// `qualifiedName` so re-running verify against the same reducer
    /// produces the same action sequences. Mirrors v1's
    /// `RoundTripStubEmitter.makeSeedHex` posture — same input →
    /// same seed → byte-stable verifier output.
    static func seedTuple(for candidate: ReducerCandidate) -> String {
        var hash = SipHasher()
        hash.combine(candidate.qualifiedName)
        let seedA = hash.finalize()
        hash = SipHasher()
        hash.combine(candidate.qualifiedName + ".b")
        let seedB = hash.finalize()
        hash = SipHasher()
        hash.combine(candidate.qualifiedName + ".c")
        let seedC = hash.finalize()
        hash = SipHasher()
        hash.combine(candidate.qualifiedName + ".d")
        let seedD = hash.finalize()
        return "0x\(String(seedA, radix: 16)), 0x\(String(seedB, radix: 16)), "
            + "0x\(String(seedC, radix: 16)), 0x\(String(seedD, radix: 16))"
    }
}
