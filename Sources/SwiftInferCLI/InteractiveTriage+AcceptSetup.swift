import PropertyLawCore
import SwiftInferCore
import SwiftInferTemplates

/// The three things `acceptDecision` assembles before it emits anything.
///
/// Split out because that function crossed SwiftLint's body-length cap three times in two days
/// — #493's generic gate, #498's argument types and #492's carrier imports each added to it —
/// and its length was never the interesting part.
extension InteractiveTriage {

    /// Draws project types, and hands over the functions those draws call.
    struct ProjectGenerators {
        /// A generator for a type, or `nil` when the caller should choose one itself.
        let expression: (String) -> String?
        /// The functions made so far for types that contain themselves. The resolver makes one when a
        /// type is first asked for, so read this once the code that draws is written.
        let declarations: () -> [String]
    }

    /// A generator for any project type, derived from its parsed shape.
    ///
    /// `GeneratorResolver` is memoized and cycle-guarded, and is built per accept so the stub
    /// emitter can render a custom-typed parameter without the subject having hand-written a
    /// `gen()`. Lifted out of `acceptDecision`, which crossed SwiftLint's body-length cap once
    /// #493's gate and #498's argument types both landed in it.
    ///
    /// - Parameter seeds: what the subject compares a syntax node against, read only when a syntax node
    ///   is asked for (#684). `nil` draws as before.
    static func customGenerators(for context: Context, seeds: SeedReading? = nil) -> ProjectGenerators {
        let corpus = context.syntaxCorpus
        return projectGenerators(
            types: presentedShapes(typeShapesByName: context.typeShapesByName, visible: context.testVisibleTypeNames),
            aliases: context.typeAliases,
            syntaxNode: corpus.map { source in
                { source.generator(for: $0, seeds: seeds?.value ?? SyntaxSeeds()) }
            }
        )
    }

    /// The templates whose stubs read `SyntaxSeeds` — the totality family, which #684 measured
    /// (`docs/plans/predicate-reach-at-source-scope.md` §2.1).
    static let seededTemplates: Set<String> = ["predicate", "input-totality", "measure-non-negativity"]

    /// A suggestion's `SyntaxSeeds`, read from its files once and only if a syntax node is drawn.
    final class SeedReading {
        private let suggestion: Suggestion
        private lazy var read = SyntaxSeeds.of(suggestion)

        init(_ suggestion: Suggestion) {
            self.suggestion = suggestion
        }

        var value: SyntaxSeeds { read }

        /// A reading for `suggestion` when its template reads seeds; otherwise `nil`, which draws
        /// uniformly.
        static func reading(_ suggestion: Suggestion) -> SeedReading? {
            guard seededTemplates.contains(suggestion.templateName) else { return nil }
            return SeedReading(suggestion)
        }
    }

    /// The type universe the resolver derives over: every scanned shape, with each class a shim
    /// will make `Sendable` presented to the kit as `@unchecked Sendable`, so it derives through
    /// its initializer (kit 4.9.0). Only test-visible classes: those are the only ones a shim may
    /// name, and so the only ones a stub can then draw.
    ///
    /// One expression for every caller — the resolver and its failure reason here, and any other
    /// command that builds the same resolver from its own scan — so a reason never describes a
    /// derivation other than the one that ran.
    static func presentedShapes(typeShapesByName: [String: TypeShape], visible: Set<String>) -> [TypeShape] {
        SendableShim.presentingShimmableClasses(Array(typeShapesByName.values), visible: visible)
    }

    /// `customGenerators(for:)` over an explicit type universe, so the choice can be tested
    /// without assembling a triage `Context`.
    ///
    /// - Parameter syntaxNode: a generator for a SwiftSyntax node type, from the package's test
    ///   snippets (`SyntaxCorpusSource`). Consulted after the project's own types, so a scanned
    ///   type that happens to be named `…Syntax` keeps its derived generator.
    static func projectGenerators(
        types: [TypeShape],
        aliases: [String: String] = [:],
        syntaxNode: ((String) -> String?)? = nil
    ) -> ProjectGenerators {
        let scoped = TypeAliasMap.resolvingNestedAliases(in: types, aliases: aliases)
        let resolver = GeneratorResolver(types: scoped, aliases: aliases)
        let explain = generatorFailureReason(types: types, aliases: aliases)
        let resolve: (String) -> DerivationStrategist.ComposedGenerator? = { name in
            resolver.customTypeGenerator(forTypeName: name)
                ?? syntaxNode?(name).map { DerivationStrategist.ComposedGenerator(expression: $0) }
        }
        let expression: (String) -> String? = { typeName in
            if let derived = resolver.customTypeGenerator(forTypeName: typeName)?.expression {
                return derived
            }
            if let node = syntaxNode?(typeName) {
                return node
            }
            if let composed = composedOverProjectTypes(typeName, resolve: resolve) {
                return composed
            }
            // **The reason is attached HERE because this closure is already threaded
            // everywhere a generator is chosen**, so naming the cause needs no signature to
            // move. Delegating to `defaultGenerator` keeps the `RawType` and
            // `DerivationStrategist.composedGenerator` arms exactly as they were — this only
            // reaches the `.todo` arm, and only when the resolver has something to say.
            //
            // ⚠ **A raw stdlib type returns `nil` here and falls through to `chooseGenerator`**, which
            // is where the subject's own literals are drawn. The resolver answers `String` with
            // `.notInUniverse`, so this closure used to render `String`'s generator itself — without
            // the literals — and the first census A/B of subject-literal drawing moved nothing for
            // exactly that reason. Every other raw type renders identically on either path.
            guard RawType(typeName: typeName) == nil, let reason = explain(typeName) else { return nil }
            return LiftedTestEmitter.defaultGenerator(for: typeName, reason: reason)
        }
        return ProjectGenerators(expression: expression) { resolver.supportingDeclarations }
    }

    /// A collection, optional or tuple of project types, composed from their derived generators.
    ///
    /// **`GeneratorResolver.customTypeGenerator` answers for a NAMED type only**, so `[LineItem]`
    /// failed as *not among the scanned types* while `LineItem` itself derived. The kit's
    /// `DerivationStrategist.composedGenerator` already builds arrays, sets, dictionaries and
    /// optionals over an element — `defaultGenerator` just calls it with no resolver, so it could
    /// only compose stdlib leaves. Measured on the 2026-09-19 corpus re-run: `[LineItem]` and
    /// `[CloneClass]` blocked 7 stubs whose element type derives.
    ///
    /// ⚠ **Returns `nil` for every type the stdlib arms already answer**, because this closure
    /// runs BEFORE them in `chooseGenerator`: letting the kit compose `String` here would replace
    /// `RawType`'s edge-biased generator — the one the structural string laws were tuned on — with
    /// the kit's plain one.
    static func composedOverProjectTypes(
        _ typeName: String,
        resolve: @escaping (String) -> DerivationStrategist.ComposedGenerator?
    ) -> String? {
        guard RawType(typeName: typeName) == nil,
              DerivationStrategist.composedGenerator(forTypeName: typeName) == nil
        else { return nil }
        return DerivationStrategist.composedGenerator(forTypeName: typeName, resolve: resolve)?.expression
    }

    static func generatorFailureReason(types: [TypeShape], aliases: [String: String] = [:]) -> (String) -> String? {
        let scoped = TypeAliasMap.resolvingNestedAliases(in: types, aliases: aliases)
        let resolver = GeneratorResolver(types: scoped, aliases: aliases)
        return { typeName in
            guard let failure = resolver.resolutionFailure(forTypeName: typeName) else {
                return nil
            }
            switch failure {
            case .notInUniverse:
                return "`\(typeName)` is not among the scanned types"

            case .ambiguous:
                return "`\(typeName)` is ambiguous — more than one scanned type has that name"

            case .aliasUnresolved(let underlying):
                return "`\(typeName)` is an alias for `\(underlying)`, which did not resolve"

            case .noStrategy(let reason):
                return reason

            case .unterminatedRecursion:
                return "`\(typeName)` derives through itself without a base case"

            @unknown default:
                // A case the kit adds later must not silently read as "no reason": the marker
                // falls back to its unexplained form, which is what it said before this existed.
                return nil
            }
        }
    }

    /// `chooseGenerator` with the accept path's resolver already bound.
    ///
    /// A local rather than a multi-line call at each site: the stub builders read better with a
    /// single-line `generator:` argument, and SwiftLint's multiline-arguments-brackets rule
    /// objects to the wrapped form.
    static func boundGenerator(
        for suggestion: Suggestion,
        customGenerator: ((String) -> String?)?
    ) -> (String) -> String {
        { typeName in
            chooseGenerator(for: suggestion, typeName: typeName, customGenerator: customGenerator)
        }
    }

    /// How to construct a class receiver at the call site, or `nil` for a caller with no source.
    static func receiverExpression(for context: Context) -> ((String) -> String?)? {
        context.receiverConstructions.map { source in { source.expression(for: $0) } }
    }

    /// Why a suggestion is withdrawn before any emitter runs, or `nil` to go on and write it.
    ///
    /// Every gate withdraws a stub that could never compile whatever the generator, import or
    /// budget: one names a type parameter (#493), one orders a `monotonicity` pair over a type
    /// nothing makes `Comparable`, one compares carriers with `==` over a type nothing makes
    /// `Equatable`, one splices a bare call to a `throws` subject into a property closure that
    /// cannot propagate, and one compares a `determinism` subject's RESULTS with `==` over a type
    /// nothing makes `Equatable`. Lifted out of `handleAccept` for its body-length cap.
    static func gateDeclineReason(for suggestion: Suggestion, context: Context) -> String? {
        suggestion.unfoundCallee.map {
            "the test calls `\($0)`, and the scan doesn't tell for certain which function that is"
        } ?? GenericSubjectGate.declineReason(
            for: suggestion,
            genericParametersByName: context.genericParametersByName
        ) ?? UnorderedCarrierGate.declineReason(
            for: suggestion, typeNames: context.typeNames
        ) ?? unlessTestsCompare(context) { equality in
            UnequatableCarrierGate.declineReason(
                for: suggestion, typeShapesByName: context.typeShapesByName, typeNames: context.typeNames,
                equalityOutsideInheritance: equality
            )
        } ?? ThrowingSubjectGate.declineReason(for: suggestion) ?? unlessTestsCompare(context) { equality in
            UnequatableResultGate.declineReason(
                for: suggestion,
                typeShapesByName: context.typeShapesByName,
                inheritedTypesByName: context.inheritedTypesByName,
                equalityOutsideInheritance: equality
            )
        }
    }

    /// What a gate says about the types that the sources make `Equatable`, and, only if it turns the law down,
    /// about those of the test target too.
    private static func unlessTestsCompare(_ context: Context, _ gate: (Set<String>) -> String?) -> String? {
        guard let reason = gate(context.equalityOutsideInheritance) else { return nil }
        guard let inTests = context.equalityInTests else { return reason }
        return gate(context.equalityOutsideInheritance.union(inTests.names))
    }

    /// Say why no stub was written, naming the cause rather than the template where it can.
    ///
    /// **Two unlike causes used to share one sentence**, and the shared one named the template —
    /// so a subject that simply could not be called was reported as a gap in the tool.
    /// `StubApplicationArity` answers first when it has something to say.
    static func reportNoStub(for suggestion: Suggestion, context: Context) {
        context.diagnostics.writeDiagnostic(noStubNote(for: suggestion))
    }

    /// The note `reportNoStub` writes, pure so the choice of sentence can be tested.
    ///
    /// **A deliberate decline answers first** (#478). A template declined by design has no
    /// writer at ANY arity, so its reason is the truer one even where the subject's arity would
    /// also have declined it — and saying *by design* stops a reader waiting for a writer.
    static func noStubNote(for suggestion: Suggestion) -> String {
        let reason = DeliberateStubDecline.reason(forTemplate: suggestion.templateName)
            ?? StubApplicationArity.declineReason(for: suggestion)
        if let reason {
            return "note: no stub written — \(reason); decision recorded without writing a file"
        }
        return "note: no stub writeout available for template '\(suggestion.templateName)' in v1; "
            + "decision recorded without writing a file"
    }

    /// The two maps `VerifyImportSet` needs, or `nil` for a caller with no package on disk.
    ///
    /// Lifted out of `acceptDecision` for its body-length cap, which three separate additions
    /// have now pushed it past (#493's gate, #498's argument types, and this).
    static func carrierImports(for context: Context) -> CarrierImports? {
        context.packageRoot.map {
            CarrierImports(
                typeShapesByName: context.typeShapesByName,
                sourceFileByTypeName: context.sourceFileByTypeName,
                packageRoot: $0,
                receiverConstructions: context.receiverConstructions?.allHarvested ?? [],
                aliases: context.typeNames.aliases
            )
        }
    }
}
