import Foundation
import SwiftInferCore
import SwiftInferTemplates

/// V1.89 lint pass — small I/O bundle for the interactive-triage path,
/// lifted from the four individual `Discover.run` params (`promptInput`,
/// `output`, `diagnostics`, `dryRun`) so `runInteractiveBranch` stays
/// at 5 params. File-scope rather than nested under `Discover` to keep
/// SwiftLint's nesting cap satisfied.
struct DiscoverInteractiveIO {
    let prompt: any PromptInput
    let output: any DiscoverOutput
    let diagnostics: any DiagnosticOutput
    let dryRun: Bool

    /// `--output-dir`, when the caller passed one. Rides here rather than as a sixth
    /// `runInteractiveBranch` parameter — the bundle exists for exactly that cap, and a
    /// destination the user named at the command line is of a piece with the rest of the
    /// interactive path's IO.
    let outputDirectoryOverride: URL?
}

/// `Discover`'s behavior — split out of `SwiftInferCommand.swift` to keep that
/// file within the `file_length` limit and the `Discover` struct's primary
/// declaration within the `type_body_length` limit. Property wrappers
/// (`@Option`/`@Flag`) are stored properties and must stay in the primary
/// struct declaration; everything else — directory resolution, the
/// `ArgumentParser` entry point, and the pure pipeline — moves here.
extension SwiftInferCommand.Discover {

    /// Resolves the directory to scan from exactly one of `--target` / `--sources`.
    ///
    /// `--target` keeps the SwiftPM `Sources/<target>/` convention; `--sources` scans a directory
    /// as given (the Xcode escape hatch, C1). Passing both is ambiguous and passing neither leaves
    /// nothing to scan — both are loud errors rather than a silent default, the same
    /// no-confident-zero discipline the rest of this command holds to.
    /// Now a thin forwarder — the body moved to `TargetDirectory.resolveScan(target:sources:)` so
    /// the other scanning commands could stop being SwiftPM-only. It stays because callers and
    /// tests name it, and because `Discover` is where the escape hatch was first argued for.
    public static func resolveScanDirectory(target: String?, sources: String?) throws -> URL {
        try TargetDirectory.resolveScan(target: target, sources: sources)
    }

    /// Resolves the scan directory, inferring it when neither flag is given, and runs `discover`.
    public func run() throws {
        // Infers the scope when neither flag is given, rather than erroring — the lint→infer
        // hop's first-attempt failure. Only `discover` does this; see
        // `TargetDirectory.resolveScanInferring` for why the other scanning commands keep the
        // loud error, and why the several-modules case scans everything instead of picking one.
        let scan = try TargetDirectory.resolveScanInferring(target: target, sources: sources)
        if let note = scan.note {
            FileHandle.standardError.write(Data("note: \(note)\n".utf8))
        }
        let directory = scan.directory
        let explicitVocabularyPath = vocabulary.map { URL(fileURLWithPath: $0) }
        let explicitConfigPath = config.map { URL(fileURLWithPath: $0) }
        let explicitTestDirPath = testDir.map { URL(fileURLWithPath: $0) }
        let seedManifest = try seeds.map { try Self.loadSeedManifest(at: URL(fileURLWithPath: $0)) }
        try Self.run(
            directory: directory,
            output: PrintOutput(),
            includePossible: SettingOverride(includePossible, enabledBy: .includePossible),
            explicitVocabularyPath: explicitVocabularyPath,
            explicitConfigPath: explicitConfigPath,
            explicitTestDirectory: explicitTestDirPath,
            explicitOutputDirectory: outputDir.map { URL(fileURLWithPath: $0) },
            packsOverride: packs,
            statsOnly: statsOnly,
            effectAnnotations: effectAnnotations,
            docstringAdvice: SettingOverride(docstringAdvice, enabledBy: .docstringAdvice),
            dryRun: dryRun,
            interactive: interactive,
            updateBaseline: updateBaseline,
            seedManifest: seedManifest,
            requireCorroboration: requireCorroboration,
            resolveEffects: resolveEffects,
            diagnostics: PrintDiagnosticOutput()
        )
    }

    /// Pure pipeline — exposed at the type level so tests exercise
    /// discovery without going through ArgumentParser or stdout.
    ///
    /// Precedence per the M2 plan: CLI > config > defaults. A
    /// `.notGiven` `includePossible` means "no CLI flag passed; let config
    /// (or the default) decide". An explicit value wins over both. Same
    /// shape for `explicitVocabularyPath`: when nil, the CLI looks
    /// at `[discover].vocabularyPath` in config; when also unset
    /// there, falls back to the conventional walk-up location.
    public static func run(
        directory: URL,
        output: any DiscoverOutput,
        includePossible: SettingOverride = .notGiven,
        explicitVocabularyPath: URL? = nil,
        explicitConfigPath: URL? = nil,
        explicitTestDirectory: URL? = nil,
        explicitOutputDirectory: URL? = nil,
        packsOverride: String? = nil,
        statsOnly: Bool = false,
        effectAnnotations: Bool = false,
        docstringAdvice: SettingOverride = .notGiven,
        dryRun: Bool = false,
        interactive: Bool = false,
        updateBaseline: Bool = false,
        seedManifest: SeedManifest? = nil,
        requireCorroboration: Bool = false,
        resolveEffects: Bool = false,
        promptInput: any PromptInput = StdinPromptInput(),
        diagnostics: any DiagnosticOutput = PrintDiagnosticOutput()
    ) throws {
        let evidence = loadEvidence(directory: directory, diagnostics: diagnostics)
        // The manifest reaches the pipeline as well as the focus below, because a seed naming an
        // access-restricted function must rescue it into template ANALYSIS — which happens inside
        // the pipeline — and not merely survive the focus applied to the pipeline's result.
        let pipeline = try collectVisibleSuggestions(
            directory: directory,
            diagnostics: diagnostics,
            includePossible: includePossible,
            docstringAdvice: docstringAdvice,
            explicitVocabularyPath: explicitVocabularyPath,
            explicitConfigPath: explicitConfigPath,
            explicitTestDirectory: explicitTestDirectory,
            packsOverride: packsOverride,
            evidence: evidence,
            seedManifest: seedManifest,
            requireCorroboration: requireCorroboration,
            resolveEffects: resolveEffects
        )
        let visible = focus(pipeline, with: seedManifest, diagnostics: diagnostics)

        warnIfConflictingModes(interactive: interactive, updateBaseline: updateBaseline, diagnostics: diagnostics)
        if interactive {
            try runInteractiveBranch(
                visible: visible, pipeline: pipeline, directory: directory,
                triageIO: interactiveIO(
                    prompt: promptInput, output: output, dryRun: dryRun,
                    diagnostics: diagnostics, outputDirectoryOverride: explicitOutputDirectory
                ),
                evidenceByIdentity: evidence.verifyByIdentity
            )
            return
        }
        if updateBaseline {
            try runUpdateBaseline(
                suggestions: dryRun ? visible : withBestOfEachTarget(
                    visible, scanned: directory, paths: (explicitVocabularyPath, explicitConfigPath),
                    evidence: evidence,
                    isNarrowed: seedManifest != nil || packsOverride != nil || requireCorroboration
                ),
                packageRoot: pipeline.packageRoot ?? directory, dryRun: dryRun, output: output
            )
        }
        renderTerminalOutput(
            visible: visible,
            context: RenderContext(
                pipeline: pipeline,
                evidence: evidence,
                seedManifest: seedManifest,
                decisions: loadDecisions(for: pipeline.packageRoot ?? directory, diagnostics: diagnostics),
                statsOnly: statsOnly,
                effectAnnotations: effectAnnotations
            ),
            output: output
        )
    }

    /// Everything the rendering tail needs that is not the suggestion list.
    ///
    /// Bundled rather than passed loose so the extraction stays inside both the
    /// `function_parameter_count` cap and the `function_body_length` cap it was
    /// made to satisfy. The grouping is not arbitrary: all four are *context*
    /// about the run, and the two switches in particular gate advisory sections
    /// that never enter accept / verify.
    struct RenderContext {
        let pipeline: PipelineResult
        let evidence: DiscoverEvidenceInputs
        let seedManifest: SeedManifest?
        /// What was decided with `--interactive`: the list leaves out what was accepted or rejected.
        let decisions: Decisions
        let statsOnly: Bool
        let effectAnnotations: Bool
    }

    /// The default (non-interactive, non-baseline) rendering tail.
    ///
    /// Extracted when `--resolve-effects` pushed `run` one line past the
    /// `function_body_length` cap. The seam is the natural one rather than an
    /// arithmetic split: everything above decides WHAT to show, this decides how
    /// to show it.
    private static func renderTerminalOutput(
        visible: [Suggestion],
        context: RenderContext,
        output: any DiscoverOutput
    ) {
        let pipeline = context.pipeline
        // Hidden here, and not in the pipeline, because drift, the index and the baseline need them all.
        let undecided = visible.filter { !context.decisions.isSettled($0) }
        // Only the evidence that is actually about the code being rendered. The RAW map here
        // was a real defect: `render` derives the displayed tier via
        // `promoted(byVerifyOutcome:)`, so a row whose `+50` the staleness gate had correctly
        // withheld still printed `Verified` — directly above its own caveat saying the
        // evidence was not being applied. Measured at 4 rows on `SwiftInferCore` the day the
        // gate shipped. Scoring and rendering must not be able to disagree, so both go
        // through `VerifyEvidenceScoring`.
        let applicableEvidence = VerifyEvidenceScoring.applicable(
            to: undecided,
            evidenceByIdentity: context.evidence.verifyByIdentity,
            currentFingerprintByIdentity: fingerprintsByIdentity(
                for: undecided, summaries: pipeline.summaries
            )
        )
        renderAndWrite(
            visible: undecided,
            statsOnly: context.statsOnly,
            evidenceByIdentity: applicableEvidence,
            output: output,
            decidedCount: visible.count - undecided.count,
            effectAnnotations: context.effectAnnotations
                ? EffectAnnotationAdvice.adviceList(from: pipeline.summaries) : [],
            docstringAdvice: docstringAdviceIfEnabled(
                pipeline: pipeline, visible: visible, seedManifest: context.seedManifest
            ),
            refutedLaws: pipeline.refutedLaws,
            coverage: pipeline.coverage
        )
    }

    /// The docstring advisory, or nothing when it is switched off — both halves, so
    /// `--no-docstring-advice` and the config key silence the compact `--seeds` block too.
    ///
    /// The effective setting rides on `PipelineResult` rather than being re-read
    /// here, because the pipeline has already loaded the config — this keeps the
    /// CLI > config > default precedence in one place (`resolvePipelineSetup`)
    /// and saves a second `ConfigLoader.load`.
    ///
    /// `pipeline.suggestions` is what a run without seeds shows; the advice for a function outside
    /// the seed focus is decided on it rather than on the focused `visible` list. See
    /// `docstringAdvice(summaries:suggestions:unfocusedSuggestions:seedManifest:)`.
    ///
    /// Internal rather than `private` so a test can pin which list each half gets HERE. Handing the
    /// unseeded half `visible` instead changed no rendered line on SwiftAssist @52823df, so no
    /// output test can see that swap.
    static func docstringAdviceIfEnabled(
        pipeline: PipelineResult,
        visible: [Suggestion],
        seedManifest: SeedManifest?
    ) -> DocstringAdvice {
        guard pipeline.docstringAdvice else { return DocstringAdvice() }
        return docstringAdvice(
            summaries: pipeline.summaries,
            suggestions: visible,
            unfocusedSuggestions: pipeline.suggestions,
            seedManifest: seedManifest,
            oracleContext: ReferenceOracleContext(pipeline: pipeline)
        )
    }

    /// Gather `run`'s four loose IO arguments into the struct that already exists for them.
    ///
    /// Extracted because threading the seed manifest into the pipeline put `Discover.run` one
    /// line over the 50-line body cap. A wrapper taking all eight arguments was tried first and
    /// tripped `function_parameter_count` — which was the rule making the right point: the thing
    /// worth naming here is the IO bundle, not another pass-through.
    private static func interactiveIO(
        prompt: any PromptInput,
        output: any DiscoverOutput,
        dryRun: Bool,
        diagnostics: any DiagnosticOutput,
        outputDirectoryOverride: URL?
    ) -> DiscoverInteractiveIO {
        DiscoverInteractiveIO(
            prompt: prompt,
            output: output,
            diagnostics: diagnostics,
            dryRun: dryRun,
            outputDirectoryOverride: outputDirectoryOverride
        )
    }

    /// V1.89 lint pass — extracted from `Discover.run`. Builds the
    /// `InteractiveTriage.Context` and hands off to `runInteractive`.
    /// Same control flow as before the extraction.
    private static func runInteractiveBranch(
        visible: [Suggestion],
        pipeline: PipelineResult,
        directory: URL,
        triageIO: DiscoverInteractiveIO,
        evidenceByIdentity: [String: VerifyEvidence]
    ) throws {
        let packageRoot = pipeline.packageRoot ?? directory
        // #414 — resolved ONCE per run, not per accept: the destination is a property of
        // the package, and a note repeated nineteen times is a note nobody reads. Emitted
        // whether or not anything is accepted, because the reader deciding whether to accept
        // is exactly who needs to know where it would land.
        let destination = GeneratedStubDestination.resolve(
            packageRoot: packageRoot,
            scanDirectory: directory,
            outputDirectoryOverride: triageIO.outputDirectoryOverride
        )
        triageIO.diagnostics.writeDiagnostic("note: \(destination.note)")
        var context = InteractiveTriage.Context(
            prompt: triageIO.prompt,
            output: triageIO.output,
            diagnostics: triageIO.diagnostics,
            outputDirectory: packageRoot,
            dryRun: triageIO.dryRun,
            generatedRoot: destination.generatedRoot,
            proposalsByType: RefactorBridgeOrchestrator.proposals(
                from: visible,
                inverseElementPairs: pipeline.inverseElementPairs
            ),
            equivalenceClassHintsByIdentity: pipeline.equivalenceClassHintsByIdentity,
            consumerProducerChainHintsByIdentity: pipeline.consumerProducerChainHintsByIdentity,
            verifyEvidenceByIdentity: evidenceByIdentity,
            typeShapesByName: pipeline.typeShapesByName,
            // #415 — the same manifest lookup `GeneratedStubDestination` already makes to rank
            // test targets. A stub has to name its subject, and for a target rooted anywhere but
            // `Sources/<Module>/` the per-file heuristic cannot say what to import.
            moduleUnderTest: GeneratedStubDestination.module(
                forScanDirectory: directory,
                packageRoot: packageRoot
            ),
            // #493 — already computed for `scaffold-kit-suites`, and dropped here until now.
            genericParametersByName: pipeline.genericParametersByName,
            // #492 — the same map the index path already consumes. It was computed and dropped.
            sourceFileByTypeName: pipeline.sourceFileByTypeName,
            inheritedTypesByName: pipeline.inheritedTypesByName,
            packageRoot: packageRoot
        )
        context.testVisibleTypeNames = pipeline.testVisibleTypeNames
        context.isolatedConstructionFacts = pipeline.isolatedConstructionFacts
        context.typeAliases = pipeline.typeAliases
        context.typeNames = pipeline.typeNames
        context.equalityOutsideInheritance = pipeline.equalityOutsideInheritance
        context.equalityInTests = EqualityInTests(
            packageRoot: packageRoot, generatedRoot: destination.generatedRoot, scannedDirectory: directory,
            testDirectories: pipeline.testDirectories, typeNames: context.typeNames
        )
        context.syntaxCorpus = SyntaxCorpusSource(
            packageRoot: packageRoot,
            generatedRoot: destination.generatedRoot,
            dryRun: triageIO.dryRun
        )
        context.receiverConstructions = ReceiverConstructionSource(
            packageRoot: packageRoot,
            wanted: Set(pipeline.typeShapesByName.keys)
        )
        try runInteractive(suggestions: visible, packageRoot: packageRoot, context: context)
    }
}
