import SwiftInferCore

/// V1.18.A — read-only resolver context threaded into per-summary and
/// per-pair collection helpers. Bundled to keep helper signatures under
/// SwiftLint's parameter-count ceiling as more resolvers are added (the
/// v1.18 plan adds `carrierKindResolver`; v1.19 adds `liftedTransformations`).
/// Mirrors `EquatableResolver` + `inheritedTypesByName` being built once
/// per `discover` call and reused across every per-template `suggest`
/// invocation.
struct CollectionResolverContext {
    let vocabulary: Vocabulary
    let inheritedTypesByName: [String: Set<String>]
    let carrierKindResolver: CarrierKindResolver?
    /// V1.19.A — corpus-wide lifted-transformation set, available to the
    /// V1.19.B-D template fan-out sites (Idempotence, IdentityElement,
    /// Composition, InversePair). Empty when no mutating-func summaries
    /// pass the strict value-semantic carrier gate.
    let liftedTransformations: [LiftedTransformation]
}

/// Mutable accumulator used inside `collectSuggestions`. Keeps the
/// three parallel collections in one place so the per-summary /
/// per-pair helpers don't have to thread three `inout` parameters
/// each. `contradictionTypes` feeds the M3.4 detector;
/// `generatorTypes` feeds the M4.2 selector. Both are sparse — only
/// suggestions that need per-suggestion type context are recorded.
struct SuggestionCollector {
    var suggestions: [Suggestion] = []
    var contradictionTypes: [SuggestionIdentity: [String]] = [:]
    var generatorTypes: [SuggestionIdentity: String] = [:]

    mutating func record(
        _ suggestion: Suggestion,
        contradictionTypes contradictionTypeValues: [String]? = nil,
        generatorType: String? = nil
    ) {
        suggestions.append(suggestion)
        if let contradictionTypeValues {
            contradictionTypes[suggestion.identity] = contradictionTypeValues
        }
        if let generatorType {
            generatorTypes[suggestion.identity] = generatorType
        }
    }
}

extension TemplateRegistry {

    /// Run every shipped template against `summaries` + `identities`
    /// and bundle the resulting suggestions with their per-identity
    /// type context. Pulled out of `discover` so the orchestration
    /// function stays readable as a five-step pipeline (collect →
    /// drop → select generator → cross-validate → sort).
    ///
    /// V1.5.2 — `inheritedTypesByName` is the corpus-wide name →
    /// inheritance-clause-union index built by
    /// `ProtocolCoverageMap.inheritedTypesIndex(from:)`; threaded into
    /// the six algebraic templates whose `assumedKitCoverage(...)`
    /// helpers suppress suggestions whose property is already covered
    /// by the candidate type's existing conformance.
    static func collectSuggestions(
        summaries: [FunctionSummary],
        identities: [IdentityCandidate],
        vocabulary: Vocabulary,
        equatableResolver: EquatableResolver,
        inheritedTypesByName: [String: Set<String>] = [:],
        carrierKindResolver: CarrierKindResolver? = nil,
        liftedTransformations: [LiftedTransformation] = [],
        typeDecls: [TypeDecl] = []
    ) -> SuggestionCollector {
        // Corpus-wide union of names referenced as the closure-position
        // argument of any `.reduce(_, X)` call — feeds the associativity
        // reducer/builder-usage signal (PRD §5.3, +20). Computed once per
        // discover so per-summary template calls are O(1) lookups.
        let reducerOps: Set<String> = Set(summaries.flatMap(\.bodySignals.reducerOpsReferenced))
        // Subset whose `.reduce(seed, op)` seed was identity-shaped — feeds
        // identity-element's accumulator-with-empty-seed signal (+20).
        let opsWithIdentitySeed = Set(summaries.flatMap(\.bodySignals.reducerOpsWithIdentitySeed))
        let context = CollectionResolverContext(
            vocabulary: vocabulary,
            inheritedTypesByName: inheritedTypesByName,
            carrierKindResolver: carrierKindResolver,
            liftedTransformations: liftedTransformations
        )
        var collector = SuggestionCollector()
        for summary in summaries {
            collectPerSummarySuggestions(
                summary: summary,
                reducerOps: reducerOps,
                context: context,
                into: &collector
            )
        }
        // Case 7 Part 2 — synthesized codec *decode* summaries from struct
        // initializers are merged into the pairing input ONLY (never the
        // per-summary pass above, so no other template sees them); the
        // round-trip scorer treats an init-derived half via `isInitializer`.
        for pair in FunctionPairing.candidates(
            in: summaries + InitializerDecodeSynthesizer.summaries(from: typeDecls),
            conformances: inheritedTypesByName
        ) {
            collectPerPairSuggestions(
                pair: pair,
                equatableResolver: equatableResolver,
                context: context,
                into: &collector
            )
        }
        collectDifferential(summaries, typeDecls, into: &collector)
        collectIdentityElementSuggestions(
            summaries: summaries,
            identities: identities,
            opsWithIdentitySeed: opsWithIdentitySeed,
            context: context,
            into: &collector
        )
        collectDualStyleSuggestions(
            summaries: summaries,
            context: context,
            into: &collector
        )
        collectValueLawSuggestions(summaries: summaries, into: &collector)
        collectShapeSuggestions(summaries: summaries, typeDecls: typeDecls, context: context, into: &collector)
        collectLiftedSuggestions(
            lifted: liftedTransformations,
            identities: identities,
            context: context,
            into: &collector
        )
        return collector
    }
    /// IdentityElement template fan-out — kept as a helper so
    /// `collectSuggestions` stays under the SwiftLint function-body
    /// budget as new template fan-outs accumulate (V1.18.C dual-style,
    /// V1.19.B lift admission).
    private static func collectIdentityElementSuggestions(
        summaries: [FunctionSummary],
        identities: [IdentityCandidate],
        opsWithIdentitySeed: Set<String>,
        context: CollectionResolverContext,
        into collector: inout SuggestionCollector
    ) {
        for pair in IdentityElementPairing.candidates(in: summaries, identities: identities) {
            if let suggestion = IdentityElementTemplate.suggest(
                for: pair,
                opsWithIdentitySeed: opsWithIdentitySeed,
                inheritedTypesByName: context.inheritedTypesByName,
                carrierKindResolver: context.carrierKindResolver
            ) {
                collector.record(suggestion, generatorType: generatorType(for: pair.operation))
            }
        }
    }

    private static func collectDualStyleSuggestions(
        summaries: [FunctionSummary],
        context: CollectionResolverContext,
        into collector: inout SuggestionCollector
    ) {
        for pair in DualStylePairing.candidates(in: summaries, vocabulary: context.vocabulary) {
            if let suggestion = DualStyleConsistencyTemplate.suggest(
                for: pair,
                carrierKindResolver: context.carrierKindResolver,
                inheritedTypesByName: context.inheritedTypesByName
            ) {
                collector.record(
                    suggestion,
                    generatorType: pair.mutatingMember.containingTypeName
                )
            }
        }
    }

    /// V1.19.B-D — emit lifted-mutation suggestions for each admissible
    /// `LiftedTransformation`. v1.19 fans out across IdempotenceTemplate
    /// (V1.19.B), CompositionTemplate (V1.19.C), LiftedIdentityElementPairing +
    /// IdentityElementTemplate (V1.19.C). InversePairTemplate lift admission
    /// (V1.19.D) hooks in here next. No-op when no carrier-kind resolver is
    /// supplied (the lifted-suggest path always emits the carrier signal so
    /// the resolver is load-bearing).
    private static func collectLiftedSuggestions(
        lifted: [LiftedTransformation],
        identities: [IdentityCandidate],
        context: CollectionResolverContext,
        into collector: inout SuggestionCollector
    ) {
        guard let resolver = context.carrierKindResolver else { return }
        for transformation in lifted {
            collectLiftedTemplatesForOne(
                transformation: transformation,
                context: context,
                resolver: resolver,
                into: &collector
            )
        }
        for pair in LiftedIdentityElementPairing.candidates(
            in: lifted,
            identities: identities
        ) {
            if let suggestion = IdentityElementTemplate.suggest(
                forLifted: pair,
                carrierKindResolver: resolver
            ) {
                collector.record(suggestion, generatorType: pair.operation.carrier)
            }
        }
        for pair in InverseLiftedPairing.candidates(
            in: lifted,
            vocabulary: context.vocabulary
        ) {
            if let suggestion = InversePairTemplate.suggest(
                forLifted: pair,
                carrierKindResolver: resolver
            ) {
                collector.record(suggestion, generatorType: pair.forward.carrier)
            }
        }
    }

    /// Per-`LiftedTransformation` template fan-out. Idempotence (V1.19.B)
    /// and Composition (V1.19.C) both score against a single transformation;
    /// pair-based templates (LiftedIdentityElementPairing, V1.19.D's
    /// InverseLiftedPairing) iterate at the call site.
    private static func collectLiftedTemplatesForOne(
        transformation: LiftedTransformation,
        context: CollectionResolverContext,
        resolver: CarrierKindResolver,
        into collector: inout SuggestionCollector
    ) {
        if let suggestion = IdempotenceTemplate.suggest(
            forLifted: transformation,
            carrierKindResolver: resolver,
            vocabulary: context.vocabulary,
            inheritedTypesByName: context.inheritedTypesByName
        ) {
            collector.record(suggestion, generatorType: transformation.carrier)
        }
        if let suggestion = CompositionTemplate.suggest(
            forLifted: transformation,
            carrierKindResolver: resolver,
            vocabulary: context.vocabulary
        ) {
            collector.record(suggestion, generatorType: transformation.carrier)
        }
    }

    /// Idempotence + commutativity + associativity all fire per
    /// summary; this helper keeps the per-summary loop body readable
    /// by encapsulating the constructions in one place.
    private static func collectPerSummarySuggestions(
        summary: FunctionSummary,
        reducerOps: Set<String>,
        context: CollectionResolverContext,
        into collector: inout SuggestionCollector
    ) {
        let summaryGenType = generatorType(for: summary)
        collectAlgebraicShapeSuggestions(
            summary: summary,
            reducerOps: reducerOps,
            context: context,
            generatorType: summaryGenType,
            into: &collector
        )
        if let suggestion = MonotonicityTemplate.suggest(for: summary, vocabulary: context.vocabulary) {
            collector.record(suggestion, generatorType: summaryGenType)
        }
        // An additive measure over an array `[T]` — a monoid homomorphism
        // `h(a + b) == h(a) + h(b)`.
        if let suggestion = HomomorphismTemplate.suggest(for: summary) {
            collector.record(suggestion, generatorType: summaryGenType)
        }
        // Its multiplicative sibling — `abs`/`signum` over `Int`, `h(a * b) == h(a) * h(b)`.
        if let suggestion = HomomorphismTemplate.suggestMultiplicative(for: summary) {
            collector.record(suggestion, generatorType: summaryGenType)
        }
        // A lone measure — `count` / `size` / `magnitude` — owes the one free
        // law of a cardinality: `measure >= 0`. Generates the argument for a
        // 1-parameter measure, else the receiver (a measure of `self`).
        if let suggestion = MeasureTemplate.suggest(for: summary) {
            collector.record(
                suggestion,
                generatorType: summary.parameters.first?.typeText ?? summary.containingTypeName
            )
        }
        // A named role — `sorted`, `clamped`, `lowercased` — owes the guarantee its name
        // names, OF ITS OUTPUT. Same pattern as the measure above, widened past `>= 0`:
        // the catalogue supplies the predicate rather than discovering it, which is what
        // `postcondition-law-declined.md` measured at ~33 sites and ~97% precision after
        // two discovery routes were declined at ~5 and ~13.
        if let suggestion = RolePostconditionTemplate.suggest(for: summary) {
            collector.record(
                suggestion,
                generatorType: summary.parameters.first?.typeText ?? summary.containingTypeName
            )
        }
        // The same catalogue, asked a second question: is that guarantee CLOSED? Where it is,
        // reapplying the operation changes nothing. Measured at 25 sites across 20 corpora, 24 of
        // them unreachable by `idempotence` — see `S3ShapeCensusMeasuredTests`.
        if let suggestion = RoleClosureTemplate.suggest(for: summary) {
            collector.record(
                suggestion,
                generatorType: RoleClosureTemplate.transformedType(of: summary)
            )
        }
        if let suggestion = InvariantPreservationTemplate.suggest(for: summary) {
            collector.record(suggestion, generatorType: summaryGenType)
        }
    }

    /// Round-trip + inverse-pair both fire per pair. `InversePairTemplate`
    /// gates internally on `EquatableResolver` so Equatable T defers to
    /// RoundTrip and only `.notEquatable` / `.unknown` fire here. No
    /// `contradictionTypes` plumbed for InversePair — ContradictionDetector
    /// would otherwise drop the very suggestions this template is
    /// designed to surface.
    private static func collectPerPairSuggestions(
        pair: FunctionPair,
        equatableResolver: EquatableResolver,
        context: CollectionResolverContext,
        into collector: inout SuggestionCollector
    ) {
        if let suggestion = RoundTripTemplate.suggest(
            for: pair,
            vocabulary: context.vocabulary,
            inheritedTypesByName: context.inheritedTypesByName,
            carrierKindResolver: context.carrierKindResolver
        ) {
            collector.record(
                suggestion,
                contradictionTypes: roundTripTypes(for: pair),
                generatorType: generatorType(for: pair)
            )
        }
        // Normal-form / retract — coexists with round-trip deliberately:
        // round-trip carries the CONJECTURE (`print(parse(s)) == s`, false for
        // a lossy printer) and this carries the ENTAILMENT that holds either
        // way. See `NormalFormTemplate`.
        if let suggestion = NormalFormTemplate.suggest(for: pair) {
            collector.record(suggestion, generatorType: generatorType(for: pair))
        }
        if let suggestion = InversePairTemplate.suggest(
            for: pair,
            vocabulary: context.vocabulary,
            equatableResolver: equatableResolver,
            inheritedTypesByName: context.inheritedTypesByName,
            carrierKindResolver: context.carrierKindResolver
        ) {
            collector.record(suggestion, generatorType: generatorType(for: pair))
        }
    }

    /// PRD §5.6 #2 — every type that has to classify Equatable for the
    /// commutativity suggestion to be testable. The type pattern guard
    /// in `CommutativityTemplate` enforces param[0] == param[1] ==
    /// return, but the detector is robust to template-side changes by
    /// listing all three.
    static func commutativityTypes(for summary: FunctionSummary) -> [String] {
        var types = summary.parameters.map(\.typeText)
        if let returnType = summary.returnTypeText {
            types.append(returnType)
        }
        return types
    }

    /// Generator-relevant `T` for a single-summary template
    /// (idempotence's `T -> T`, commutativity / associativity /
    /// identity-element's `(T, T) -> T`). For a method that takes nothing,
    /// such as `func normalized() -> Path`, it is the type the method is on, by its full name: another
    /// type can have the same last name.
    static func generatorType(for summary: FunctionSummary) -> String? {
        FunctionPairing.transformationDomain(summary).map { domain in
            summary.parameters.isEmpty ? summary.qualifiedContainingTypeName ?? domain : domain
        }
    }

    /// Generator-relevant `T` for the round-trip template. Picks the
    /// forward half's parameter type — the test sampled from `T` then
    /// asserts `g(f(t)) == t`.
    static func generatorType(for pair: FunctionPair) -> String? {
        generatorType(for: pair.forward)
    }

    /// PRD §5.6 #3 — domain and codomain on both halves of the
    /// round-trip pair.
    static func roundTripTypes(for pair: FunctionPair) -> [String] {
        var types: [String] = []
        types.append(contentsOf: pair.forward.parameters.map(\.typeText))
        if let returnType = pair.forward.returnTypeText {
            types.append(returnType)
        }
        types.append(contentsOf: pair.reverse.parameters.map(\.typeText))
        if let returnType = pair.reverse.returnTypeText {
            types.append(returnType)
        }
        return types
    }
}
