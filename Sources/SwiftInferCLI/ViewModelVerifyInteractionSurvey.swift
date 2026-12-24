import Foundation
import SwiftInferCore
import SwiftInferTemplates

/// PROTOTYPE — survey the `@Observable` carriers in a target and run each
/// resolvable (candidate × family) interaction invariant through the M1′
/// execution-backed pipeline (Observable Carrier milestone, Slice 4).
///
/// This is the ViewModel counterpart to `VerifyInteractionSurvey`: it maps a
/// `ViewModelCandidate`'s statically-surfaced invariants (the same predicates
/// `mergedWithViewModels` renders at `.possible`) to a *measured* verdict —
/// `VERIFIED` when the multi-step run holds, `REFUTED` with a counterexample
/// when a sequence breaks it. `discover-interaction` applies the promotion from the
/// recorded evidence, and withholds it from a pinned family's partial pass.
///
/// The build+run step is the injected `VerifyRunner`, so the survey logic is
/// unit-testable without a real build; `ViewModelVerifyInteractionPipeline
/// .liveRunner()` is the production seam.
enum ViewModelVerifyInteractionSurvey {

    struct Entry: Equatable, Sendable {
        let typeName: String
        let family: String
        /// The state field checked, where a model can have several (its selections).
        var subject: String?
        let result: ViewModelVerifyInteractionPipeline.StepResult
    }

    /// Run a predicate, or say why there is none to run.
    enum CheckAction: Equatable {
        case verify(predicate: String, exercisedWhen: String?)
        case skip(reason: String)
    }

    /// One invariant a candidate exposes, and what to do about it.
    struct FamilyCheck: Equatable {
        let family: String
        var subject: String?
        let action: CheckAction
    }

    /// The checks a candidate exposes. A family that doesn't apply is omitted.
    ///
    /// Referential integrity gets one entry per selection field, so a model with
    /// `selectedAlbumID` and `selectedTrackID` can't pass on the strength of one.
    ///
    /// `identifiable` is required, with no default: without one
    /// `ViewModelRefintResolver` ignores a selected ID, and this survey once left
    /// it out and said nothing (#756).
    static func familyChecks(
        for candidate: ViewModelCandidate,
        identifiable: IdentifiableResolver
    ) -> [FamilyCheck] {
        let refint = ViewModelRefintResolver.checks(candidate, identifiable: identifiable).map { check in
            switch check {
            case let .check(resolved):
                FamilyCheck(
                    family: "referential-integrity",
                    subject: resolved.selectionField,
                    action: .verify(predicate: resolved.predicate, exercisedWhen: resolved.exercisedWhen)
                )

            case let .declined(selectionField, reason):
                FamilyCheck(
                    family: "referential-integrity",
                    subject: selectionField,
                    action: .skip(reason: reason)
                )
            }
        }
        let others: [(String, String?)] = [
            ("cardinality", ViewModelCardinalityResolver.resolve(candidate)),
            ("biconditional", ViewModelBiconditionalResolver.resolve(candidate)),
            ("conservation", ViewModelConservationResolver.resolve(candidate)),
        ]
        return refint + others.compactMap { family, predicate in
            predicate.map { FamilyCheck(family: family, action: .verify(predicate: $0, exercisedWhen: nil)) }
        }
    }

    /// Verify every resolvable (candidate × family) through the M1′ pipeline.
    /// Deterministic order: candidate name, then family. `userModuleName` is
    /// forwarded to the pipeline (`nil` inlined / a module for imported).
    /// `identifiable` classifies the collections' element types — build it from
    /// the type declarations of the sources the candidates came from.
    static func run(
        candidates: [ViewModelCandidate],
        identifiable: IdentifiableResolver,
        sourceFiles: [CorpusPackager.SourceFile],
        workdir: URL,
        runner: ViewModelVerifyInteractionPipeline.VerifyRunner,
        userModuleName: String? = nil,
        family: InteractionInvariantFamily? = nil
    ) -> [Entry] {
        var entries: [Entry] = []
        for candidate in candidates.sorted(by: { $0.typeName < $1.typeName }) {
            for check in familyChecks(for: candidate, identifiable: identifiable)
            where family.map({ $0.rawValue == check.family }) ?? true {
                let result: ViewModelVerifyInteractionPipeline.StepResult
                switch check.action {
                case let .skip(reason):
                    result = .skipped(reason: reason)

                case let .verify(predicate, exercisedWhen):
                    result = ViewModelVerifyInteractionPipeline.verify(
                        candidate: candidate,
                        predicate: predicate,
                        sourceFiles: sourceFiles,
                        workdir: workdir,
                        runner: runner,
                        userModuleName: userModuleName,
                        exercisedWhen: exercisedWhen
                    )
                }
                entries.append(Entry(
                    typeName: candidate.typeName, family: check.family, subject: check.subject, result: result
                ))
            }
        }
        return entries
    }

    /// Discover the `@Observable` carriers under `sourceDirectory` and verify
    /// each against `packageRoot`'s library product for `userModuleName` (the
    /// *imported* path — the model stays in its own module). Returns `""` when
    /// there are no carriers, so the caller appends nothing.
    /// `runner` is injected (defaulting to the production imported seam) for
    /// the same reason the pipeline injects one: without it the only way to
    /// reach this function is a real `swift build`, and the fold-back step
    /// below went unwritten for two months precisely because nothing cheap
    /// could drive the whole chain. A test passes a canned outcome and asserts
    /// the store afterwards.
    static func runLive(
        sourceDirectory: URL,
        userModuleName: String,
        packageRoot: URL,
        workdirRoot: URL,
        runner: ViewModelVerifyInteractionPipeline.VerifyRunner? = nil
    ) throws -> String {
        guard let live = try surveyLive(
            sourceDirectory: sourceDirectory,
            userModuleName: userModuleName,
            packageRoot: packageRoot,
            workdirRoot: workdirRoot,
            runner: runner
        ) else { return "" }
        return render(target: userModuleName, entries: live.entries, folded: live.folded, warnings: live.warnings)
    }

    /// What `runLive` renders, for a caller with its own view.
    struct LiveSurvey {
        let candidates: [ViewModelCandidate]
        let entries: [Entry]
        let folded: FoldBack
        /// From the evidence store.
        let warnings: [String]
    }

    /// `runLive` without the rendering. `nil` when there are no carriers.
    static func surveyLive(
        sourceDirectory: URL,
        userModuleName: String,
        packageRoot: URL,
        workdirRoot: URL,
        runner: ViewModelVerifyInteractionPipeline.VerifyRunner? = nil,
        family: InteractionInvariantFamily? = nil
    ) throws -> LiveSurvey? {
        let candidates = try ViewModelDiscoverer.discover(directory: sourceDirectory)
        guard !candidates.isEmpty else { return nil }
        // Declarations only — no verdict is read, so no construction table is built.
        let typeDecls = try FunctionScanner.scanTypeDecls(directory: sourceDirectory)
        let product = PackageProductResolver.libraryProduct(
            exposingModule: userModuleName,
            packageRoot: packageRoot
        ) ?? userModuleName
        let userPackage = VerifierWorkdir.UserPackageReference(
            packagePath: packageRoot,
            productNames: [product]
        )
        // SwiftPM names a package by its directory, so a workdir named after the module
        // collides with a user package whose folder is too (`Shop/Sources/Shop`), and
        // every build fails with "product 'Shop' … not found". Hence the suffix.
        let workdir = workdirRoot
            .appendingPathComponent(".swiftinfer")
            .appendingPathComponent("vm-verify-workdir")
            .appendingPathComponent(userModuleName.replacingOccurrences(of: ".", with: "_") + "-verifier")
        let entries = run(
            candidates: candidates,
            identifiable: IdentifiableResolver(typeDecls: typeDecls),
            sourceFiles: [],
            workdir: workdir,
            runner: runner ?? ViewModelVerifyInteractionPipeline.importedRunner(userPackage: userPackage),
            userModuleName: userModuleName,
            family: family
        )
        // The fold-back this survey existed without until 2026-08-12: persist
        // what was measured so `discover-interaction` re-tiers it. Without this
        // the promotion was render-only — it lived in the terminal and died
        // there. Best-effort by design (a store failure must not fail a verify
        // run), which is also why the warnings are surfaced rather than dropped.
        let folded = foldBack(candidates: candidates, entries: entries)
        let warnings = ViewModelVerifyEvidence.recordBatch(folded.paired, packageRoot: packageRoot)
        return LiveSurvey(candidates: candidates, entries: entries, folded: folded, warnings: warnings)
    }

    /// A verdict paired with the *discover-side* suggestion it measured, plus
    /// the entries that could not be paired.
    /// A verdict deliberately not recorded because the key would be a guess.
    /// `matches == 0` = discover surfaces no such suggestion; `> 1` = it
    /// surfaces several and this survey verified one predicate.
    struct UnpairableVerdict: Equatable {
        let typeName: String
        let family: String
        let matches: Int
    }

    struct FoldBack {
        var paired: [ViewModelVerifyEvidence.Verdict] = []
        var unpairable: [UnpairableVerdict] = []
    }

    /// Pair each *ran* verdict with the suggestion whose identity it measured.
    ///
    /// **Why this cannot just record what it verified.** Evidence is keyed by
    /// `SuggestionIdentity`, whose canonical input is
    /// `family::reducerQualifiedName::subjects` — so a record only joins if it
    /// carries the identity `discover-interaction` will compute. This survey
    /// resolves an *executable* predicate (`ViewModelCardinalityResolver` et al.
    /// render a Swift expression over `probe`), which is a different string from
    /// the analyzer's subject list; re-deriving the identity here would be a
    /// fifth enumeration of the same fact, and this repo has already paid for
    /// enumerations that must agree. So the suggestions are asked for, not
    /// reconstructed.
    ///
    /// **The exactly-one rule is a soundness gate, not caution.**
    /// `referentialIntegrity`, `conservation` and `biconditional` may each
    /// surface *several* suggestions for one candidate, while the resolvers
    /// return at most one predicate per family — so `(type, family)` does not
    /// identify an invariant. (Referential integrity checks each selection and
    /// names it in `Entry.subject`, which does.) Recording under an ambiguous key would attach a
    /// measured verdict to a law that was never run, promoting it to
    /// `.verified` on someone else's evidence. Withholding under-claims; the
    /// alternative over-claims, and only one of those is recoverable.
    static func foldBack(
        candidates: [ViewModelCandidate],
        entries: [Entry],
        firstSeenAt: Date = Date()
    ) -> FoldBack {
        let byName = Dictionary(uniqueKeysWithValues: candidates.map { ($0.typeName, $0) })
        var out = FoldBack()
        for entry in entries {
            guard case let .ran(outcome, coverage) = entry.result else { continue }
            guard let candidate = byName[entry.typeName] else {
                out.unpairable.append(.init(typeName: entry.typeName, family: entry.family, matches: 0))
                continue
            }
            let matches = suggestions(checkedBy: entry, of: candidate, firstSeenAt: firstSeenAt)
            guard matches.count == 1, let suggestion = matches.first else {
                out.unpairable.append(.init(typeName: entry.typeName, family: entry.family, matches: matches.count))
                continue
            }
            out.paired.append(.init(suggestion: suggestion, outcome: outcome, coverage: coverage))
        }
        return out
    }

    /// The invariants `entry` could be about: several when a family has several and the entry
    /// doesn't say which.
    static func suggestions(
        checkedBy entry: Entry,
        of candidate: ViewModelCandidate,
        firstSeenAt: Date
    ) -> [InteractionInvariantSuggestion] {
        // `suggestions` maps `analyze` one to one, and only the latter names its subjects.
        zip(
            ViewModelInteractionAnalyzer.analyze(candidate),
            ViewModelInteractionAnalyzer.suggestions(for: candidate, firstSeenAt: firstSeenAt)
        )
        .filter { invariant, _ in
            invariant.family.rawValue == entry.family
                && (entry.subject.map { invariant.subjects == [$0] } ?? true)
        }
        .map(\.1)
    }

    /// The render-level verdict for one entry. A pass names the actions no trial
    /// could call; a counterexample stands without them.
    static func verdict(_ result: ViewModelVerifyInteractionPipeline.StepResult) -> String {
        switch result {
        case let .ran(outcome, coverage):
            let partial = coverage.disclosure.map { " — \($0)" } ?? ""
            switch outcome {
            case let .bothPass(defaultTrials, _, _):
                return "VERIFIED (\(defaultTrials) trials)\(partial)"

            case let .edgeCaseAdvisory(defaultTrials, _):
                return "ADVISORY (\(defaultTrials) trials)\(partial)"

            case let .defaultFails(detail):
                return "REFUTED (trial \(detail.trial))"

            case let .error(reason):
                return "ERROR (\(reason))"
            }

        case let .skipped(reason):
            return "skipped — \(reason)"
        }
    }

    /// A deterministic per-entry summary for the CLI. `folded` is optional so
    /// the pre-fold-back callers (and the unit tests that only exercise
    /// rendering) keep working unchanged.
    static func render(
        target: String,
        entries: [Entry],
        folded: FoldBack? = nil,
        warnings: [String] = []
    ) -> String {
        guard !entries.isEmpty else {
            return "ViewModel interaction verify — \(target)\n  (no verifiable @Observable carriers)\n"
        }
        var lines = ["ViewModel interaction verify — \(target)"]
        for entry in entries {
            let subject = entry.subject.map { " (\($0))" } ?? ""
            lines.append("  \(entry.typeName).\(entry.family)\(subject): \(verdict(entry.result))")
        }
        if let folded {
            if !folded.paired.isEmpty {
                lines.append(
                    "  evidence: recorded \(folded.paired.count) verdict(s) — "
                        + "discover-interaction will re-tier them"
                )
            }
            for verdict in folded.paired where verdict.leavesPinInPlace {
                lines.append(
                    "  evidence: \(verdict.suggestion.reducerQualifiedName).\(verdict.suggestion.family.rawValue) "
                        + "stays at Possible — lifting it takes a pass over every action"
                )
            }
            // Disclosed, never silent: a verdict that was measured and then
            // dropped is the one a reader would otherwise assume was folded in.
            for item in folded.unpairable {
                let why = item.matches == 0
                    ? "discover surfaces no suggestion for it"
                    : "discover surfaces \(item.matches) suggestions for it and this run verified one predicate"
                lines.append("  evidence: \(item.typeName).\(item.family) NOT recorded — \(why)")
            }
        }
        for warning in warnings {
            lines.append("  evidence: \(warning)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
