import Foundation
import PropertyLawCore
import SwiftInferCore
import SwiftInferTemplates

/// Accept-path for lifted-test stubs (Option A — `LiftedTestEmitter`
/// writeouts to `Tests/Generated/SwiftInfer/<template>/<file>.swift`).
/// The conformance-accept path (Option B — `LiftedConformanceEmitter`
/// writeouts) lives in `InteractiveTriage+AcceptConformance.swift`;
/// extraction helpers live in `InteractiveTriage+Extraction.swift`.
extension InteractiveTriage {

    /// Returns the URL written to (or `nil` when no file was written
    /// — dry-run, unsupported template arm, or extraction failure).
    static func handleAccept(
        suggestion discovered: Suggestion,
        context: Context
    ) throws -> URL? {
        // M11.2 / M13.3 / M16.3 — advisory writeouts dispatched on
        // templateName; hints carried out-of-band on Context (§13 row 4).
        if discovered.templateName == "equivalence-class",
           let kind = context.equivalenceClassHintsByIdentity[discovered.identity] {
            switch kind {
            case .twoClass(let hint):
                return try writeEquivalenceClassDocument(hint: hint, context: context)

            case .nClass(let hint):
                return try writeNClassEquivalenceClassDocument(hint: hint, context: context)
            }
        }
        if discovered.templateName == "consumer-producer-chain",
           let hint = context.consumerProducerChainHintsByIdentity[discovered.identity] {
            return try writeConsumerProducerChainDocument(hint: hint, context: context)
        }
        let suggestion = spelledForTestFile(discovered, typeNames: context.typeNames)
        // A whole-module resolver that derives a generator for any project type
        // from its parsed shape (memoized, cycle-guarded). Built per accept; the
        // stub emitter uses it so custom-typed parameters compile without a
        // hand-written `gen()`.
        // A stub naming a type parameter cannot compile under any budget, generator or import,
        // so it is withdrawn before an emitter spends work on it — the availability gate's
        // posture, which shipped at 0.58% of rows because it cost no laws (#493).
        if let reason = gateDeclineReason(for: suggestion, context: context) {
            context.diagnostics.writeDiagnostic(
                "note: no stub written — \(reason); decision recorded without writing a file"
            )
            return nil
        }
        let (customGenerator, drawn) = recordingGenerator(for: context, suggestion: suggestion)
        // The gates above read the suggestion as discovered; the writers read it held.
        let (writable, written) = heldStub(for: suggestion, customGenerator: customGenerator, context: context)
        guard let stub = written else {
            reportNoStub(for: writable, context: context)
            return nil
        }
        // What the stub calls runs in the same places as the stub, so the gate and the notes read both.
        let helpers = drawn.recursiveHelpers(for: stub)
        if withdrawsIsolatedConstruction(stub, helpers: helpers, context: context) { return nil }
        let path = stubDestination(for: suggestion, context: context)
        let fileName = path.lastPathComponent
        if context.dryRun {
            context.output.write("[dry-run] would write \(path.path)")
            return nil
        }
        let contents = wrappedFileContents(
            stub: stub,
            suggestion: suggestion,
            moduleUnderTest: context.moduleUnderTest,
            fileName: fileName,
            carrierImports: Self.carrierImports(for: context),
            sourceModules: context.sourceModules,
            packageRoot: context.packageRoot,
            recursiveHelpers: helpers
        )
        try writeStubFile(contents, to: path, for: suggestion, context: context)
        noteKitFloor(for: stub + helpers, context: context)
        try writeSendableShims(for: drawn.typeNames, context: context)
        return path
    }

    /// Writes an accepted stub, replacing any file an older run wrote for the same suggestion.
    static func writeStubFile(_ contents: String, to path: URL, for suggestion: Suggestion, context: Context) throws {
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(contents.utf8).write(to: path, options: .atomic)
        context.output.write("Wrote \(path.path)")
        try removeSupersededStubs(for: suggestion, replacedBy: path, context: context)
    }

    /// Removes the file an older run wrote for this same suggestion under the name stubs had
    /// before they were named for their suite — the re-accept that would have overwritten it in
    /// place, had the name not changed. See `supersededStubFiles(for:in:)`.
    static func removeSupersededStubs(for suggestion: Suggestion, replacedBy path: URL, context: Context) throws {
        for old in supersededStubFiles(for: suggestion, in: path.deletingLastPathComponent()) where old != path {
            try FileManager.default.removeItem(at: old)
            context.diagnostics.writeDiagnostic(
                "note: replaced \(old.lastPathComponent) with \(path.lastPathComponent) — the same suggestion's stub, "
                    + "under the name stub files now take from the suite they declare"
            )
        }
    }

    /// Says so when `stub` calls a kit API newer than the package resolves — see `KitAPIFloor`.
    static func noteKitFloor(for stub: String, context: Context) {
        let resolved = context.packageRoot.flatMap(KitAPIFloor.resolvedVersion(packageRoot:))
        guard let note = KitAPIFloor.note(stub: stub, resolved: resolved) else { return }
        context.diagnostics.writeDiagnostic("note: \(note)")
    }

    /// Whether `stub` is withdrawn by `IsolatedConstructionGate`, saying why when it is.
    ///
    /// Read from the stub rather than the suggestion, unlike the gates before the emitter: which
    /// initializer a generator calls is only known once the generator has been derived.
    static func withdrawsIsolatedConstruction(_ stub: String, helpers: String, context: Context) -> Bool {
        guard let reason = IsolatedConstructionGate.declineReason(
            stub: stub, facts: context.isolatedConstructionFacts, helpers: helpers
        ) else { return false }
        context.diagnostics.writeDiagnostic(
            "note: no stub written — \(reason); decision recorded without writing a file"
        )
        return true
    }

    /// The stub for `suggestion` with its receiver held where it is configuration
    /// (`HeldReceiver`), and the suggestion the writer saw — which `reportNoStub` must also see,
    /// so a decline names the call that was actually attempted.
    static func heldStub(
        for suggestion: Suggestion,
        customGenerator: @escaping (String) -> String?,
        context: Context
    ) -> (Suggestion, String?) {
        let receiverExpression = Self.receiverExpression(for: context)
        let marked = ActorReceiver.marking(
            suggestion, actorTypeNames: ActorReceiver.actorTypeNames(in: context.typeShapesByName)
        )
        let writable = HeldReceiver.writable(
            marked, receiverExpression: receiverExpression, customGenerator: customGenerator
        )
        let stub = liftedTestStub(
            for: writable, customGenerator: customGenerator, receiverExpression: receiverExpression
        )
        return (writable, stub)
    }

    /// A bounded generator for a numeric parameter type in a *determinism* stub,
    /// or `nil` for non-numeric types (the caller then chooses normally).
    ///
    /// The determinism law `f(x) == f(x)` is a tautology for a pure function, so
    /// it reveals hidden nondeterminism on *any* input — a narrow domain loses no
    /// coverage. Bounding `Int` to ±10_000 keeps unchecked arithmetic (`a * b`,
    /// `a + b`) from overflow-trapping on the full-range extremes a default
    /// `Gen<Int>.int()` would draw, which would crash the test rather than
    /// falsify the law. (Other templates keep full-range generators, where
    /// extremes do matter.)
    static func boundedDeterminismGenerator(forTypeName typeName: String) -> String? {
        switch typeName {
        case "Int":
            return "Gen<Int>.int(in: -10_000 ... 10_000)"

        default:
            return nil
        }
    }

    static func idempotentStub(
        for suggestion: Suggestion,
        customGenerator: ((String) -> String?)? = nil
    ) -> String? {
        let generatorFor = boundGenerator(for: suggestion, customGenerator: customGenerator)
        guard let evidence = suggestion.evidence.first,
              let callee = CalleeReference(evidence: evidence),
              let arity = StubApplicationArity.forTemplate(suggestion.templateName),
              callee.accepts(applicationArity: arity),
              let typeName = carrierType(for: evidence) else {
            return nil
        }
        let seed = SamplingSeed.derive(from: suggestion.identity)
        let generator = generatorFor(typeName)
        let kind = equalityKind(forTypeText: typeName)
        let dedupe = suggestion.match?.dedupeCountMatch
        // A dictionary-route dedupe returns its values in hash order, so idempotence is stated
        // without order there; strict `==` fails correct code.
        let idempotence = dedupe?.keepsFirst == false && kind == .strict
            ? LiftedTestEmitter.idempotentIgnoringOrder(
                callee: callee, typeName: typeName, seed: seed, generator: generator
            )
            : LiftedTestEmitter.idempotent(
                callee: callee, typeName: typeName, seed: seed, generator: generator, equalityKind: kind
            )
        // #671: a dedupe whose body passed the gate also owes the count laws idempotence cannot see.
        guard let dedupe else { return idempotence }
        return idempotence + "\n" + LiftedTestEmitter.dedupeCountLaws(
            callee: callee, typeName: typeName, seed: seed, generator: generator,
            keepsFirst: dedupe.keepsFirst, equalityKind: kind
        )
    }

    /// Replay-idempotency scaffold for a `ReplayIdempotenceTemplate` suggestion.
    /// Extracts the handler name, its `IdempotencyKey` parameter label (if any),
    /// and the async/throws effect markers from the evidence signature, then hands
    /// off to `LiftedTestEmitter.replayIdempotent`. Unlike the value stubs this
    /// emits a `.todo`-style scaffold — see that emitter for why.
    static func replayIdempotentStub(for suggestion: Suggestion) -> String? {
        guard let evidence = suggestion.evidence.first,
              let funcName = functionName(from: evidence.displayName) else {
            return nil
        }
        let isAsync = evidence.signature.contains(" async")
        let isThrows = evidence.signature.contains(" throws")
        // A key-from-entity builder (M6) is a pure value builder — emit the VALUE
        // form (`#assertIdempotent`), not the effect form. Distinguished by its
        // signal's marker line in the explainability block.
        let isKeyBuilder = suggestion.explainability.whySuggested
            .contains { $0.contains("Constructs an `IdempotencyKey`") }
        if isKeyBuilder {
            return LiftedTestEmitter.replayKeyBuilder(
                funcName: funcName,
                ownerType: suggestion.carrier,
                isThrows: isThrows
            )
        }
        let signature = evidence.signature
            .replacingOccurrences(of: " async throws ->", with: " ->")
            .replacingOccurrences(of: " async ->", with: " ->")
            .replacingOccurrences(of: " throws ->", with: " ->")
        let keyLabel = functionParameters(
            displayName: evidence.displayName,
            signature: signature
        )?.first { $0.type == "IdempotencyKey" }?.label
        return LiftedTestEmitter.replayIdempotent(
            funcName: funcName,
            keyLabel: keyLabel,
            ownerType: suggestion.carrier,
            isAsync: isAsync,
            isThrows: isThrows
        )
    }

    static func roundTripStub(
        for suggestion: Suggestion,
        customGenerator: ((String) -> String?)? = nil
    ) -> String? {
        let generatorFor = boundGenerator(for: suggestion, customGenerator: customGenerator)
        guard suggestion.evidence.count >= 2,
              let forwardEvidence = suggestion.evidence.first,
              let reverseEvidence = suggestion.evidence.dropFirst().first,
              let forward = CalleeReference(evidence: forwardEvidence),
              let inverse = CalleeReference(evidence: reverseEvidence),
              let arity = StubApplicationArity.forTemplate(suggestion.templateName),
              forward.accepts(applicationArity: arity),
              inverse.accepts(applicationArity: arity),
              let forwardParam = paramType(from: forwardEvidence.signature) else {
            return nil
        }
        let seed = SamplingSeed.derive(from: suggestion.identity)
        return LiftedTestEmitter.roundTrip(
            forward: forward,
            inverse: inverse,
            seed: seed,
            generator: generatorFor(forwardParam),
            equalityKind: equalityKind(forTypeText: forwardParam)
        )
    }

    static func monotonicStub(
        for suggestion: Suggestion,
        customGenerator: ((String) -> String?)? = nil
    ) -> String? {
        let generatorFor = boundGenerator(for: suggestion, customGenerator: customGenerator)
        guard let evidence = suggestion.evidence.first,
              let callee = CalleeReference(evidence: evidence),
              let arity = StubApplicationArity.forTemplate(suggestion.templateName),
              callee.accepts(applicationArity: arity),
              let typeName = paramType(from: evidence.signature),
              // `monotonicity` sorts a drawn pair with `<`, so the carrier must be orderable.
              // An `Optional` is not `Comparable`, and the resulting error names the closure
              // rather than the comparison — see `isOrderableCarrier`.
              FloatingPointEquatableTypes.isOrderableCarrier(typeText: typeName),
              let returnType = returnType(from: evidence.signature) else {
            return nil
        }
        let seed = SamplingSeed.derive(from: suggestion.identity)
        return LiftedTestEmitter.monotonic(
            callee: callee,
            typeName: typeName,
            returnType: returnType,
            seed: seed,
            generator: generatorFor(typeName)
        )
    }

    static func invariantPreservingStub(
        for suggestion: Suggestion,
        customGenerator: ((String) -> String?)? = nil
    ) -> String? {
        let generatorFor = boundGenerator(for: suggestion, customGenerator: customGenerator)
        guard let evidence = suggestion.evidence.first,
              let callee = CalleeReference(evidence: evidence),
              let arity = StubApplicationArity.forTemplate(suggestion.templateName),
              callee.accepts(applicationArity: arity),
              let typeName = paramType(from: evidence.signature),
              let invariantName = invariantKeypath(from: evidence.signature) else {
            return nil
        }
        let seed = SamplingSeed.derive(from: suggestion.identity)
        return LiftedTestEmitter.invariantPreserving(
            callee: callee,
            typeName: typeName,
            invariantName: invariantName,
            seed: seed,
            generator: generatorFor(typeName)
        )
    }

    /// V1.31.C — derives the `LiftedTestEmitter.EqualityKind` from a
    /// suggestion's carrier or forward-parameter type text. Returns
    /// `.approximate` when the type is in
    /// `FloatingPointEquatableTypes.curated` (with generic-parameter
    /// stripping) — required for `Complex`, `Double`, `Float`, etc.
    /// round-trip / idempotent / inverse-pair assertions to compile and
    /// pass under IEEE 754 rounding. Returns `.strict` otherwise
    /// (current behavior preserved for all non-FP carriers).
    ///
    /// **Module-internal** so the V1.31.C integration tests can verify
    /// the dispatch table directly without round-tripping through the
    /// full `liftedTestStub(for:)` path.
    static func equalityKind(
        forTypeText typeText: String
    ) -> LiftedTestEmitter.EqualityKind {
        FloatingPointEquatableTypes.isFloatingPointEquatable(typeText: typeText)
            ? .approximate
            : .strict
    }

    /// TestLifter M4.4 — pick the right generator string based on the
    /// suggestion's source. Mock-inferred suggestions (M4.3) carry a
    /// populated `mockGenerator` field that the
    /// `LiftedTestEmitter.mockInferredGenerator` renderer translates
    /// into a `zip(...).map { Type(...) }` shape using the kit's
    /// RawType generator factories. All other suggestions fall back to
    /// `defaultGenerator(for:)` — the M3.3 behavior preserved.
    ///
    /// **Module-private (not file-private)** so the M5.5 lifted-only
    /// dispatch helpers in `InteractiveTriage+AcceptM5.swift` can
    /// share the same dispatch without duplicating the priority order.
    /// - Parameter failureReason: consulted only on the `.todo` arm, so the marker can name the
    ///   kit's own account of why nothing derived instead of the one fixed sentence every stub
    ///   carried. Optional, because most callers do not hold a resolver and a marker without a
    ///   reason is what they rendered before.
    static func chooseGenerator(
        for suggestion: Suggestion,
        typeName: String,
        customGenerator: ((String) -> String?)? = nil,
        failureReason: ((String) -> String?)? = nil
    ) -> String {
        if suggestion.generator.source == .inferredFromTests,
           let mock = suggestion.mockGenerator {
            return LiftedTestEmitter.mockInferredGenerator(mock)
        }
        // The Codable scaffold stands in for a generator nothing could derive. `discover` looks a type up
        // as its signature spells it, so it also chose the scaffold for a nested type written `Item`.
        if suggestion.generator.source == .derivedCodableRoundTrip {
            if let derived = customGenerator?(typeName), !LiftedTestEmitter.isUnresolvedGenerator(derived) {
                return derived
            }
            return LiftedTestEmitter.codableRoundTripGenerator(for: typeName)
        }
        // Derive a generator for a custom project type — a memberwise struct, a
        // CaseIterable / RawRepresentable / payload enum — from its parsed shape,
        // so the stub compiles without the user hand-writing `gen()`. Stdlib and
        // external types have no shape, so the resolver returns nil and we fall
        // through to the stdlib mapping (or the `Type.gen()` fallback).
        if let derived = customGenerator?(typeName) {
            return derived
        }
        let reason = failureReason?(typeName)
        // The subject's own literals, for a `String` carrier only — the one type the kit mixes them
        // into — so a file is parsed only where the answer can change the stub.
        let element = LiftedTestEmitter.arrayElement(of: typeName) ?? typeName
        let literals = RawType(typeName: element) == .string ? SubjectLiterals.of(suggestion) : []
        return LiftedTestEmitter.defaultGenerator(for: typeName, reason: reason, subjectLiterals: literals)
    }

    /// Strip the optional `\(typeName).` prefix from an identity-element
    /// evidence displayName. `"IntSet.empty"` → `"empty"`; `"empty"` →
    /// `"empty"`. Used by `identityElementStub`.
    static func bareIdentityName(from displayName: String) -> String {
        guard let dotIndex = displayName.lastIndex(of: ".") else {
            return displayName
        }
        return String(displayName[displayName.index(after: dotIndex)...])
    }
}
