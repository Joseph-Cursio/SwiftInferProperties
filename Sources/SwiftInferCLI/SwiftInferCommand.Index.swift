import ArgumentParser
import Foundation
import SwiftInferCore

/// V1.33.C — `swift-infer index` subcommand (PRD §20.1). Builds (or
/// updates) `.swiftinfer/index.json` from a fresh discover pass joined
/// with the existing `.swiftinfer/decisions.json` record.
///
/// **No incremental analysis in v1.33.** The index rebuilds from a full
/// discover each run. PRD §20.1 mentions incremental as a future
/// optimization; deferred until profiling shows it's needed.

public extension SwiftInferCommand {

    struct Index: ParsableCommand {

        public static let configuration = CommandConfiguration(
            commandName: "index",
            abstract: "Build or update the SemanticIndex at `.swiftinfer/index.json` "
                + "(PRD §20.1). Joins discover output with the recorded decisions."
        )

        @Option(
            name: .long,
            help: "Name of the SwiftPM target to scan. Resolved to Sources/<target>/ relative to the working directory."
        )
        public var target: String

        /// V1.149 — the missing half of the lint→infer loop.
        ///
        /// `discover --seeds` focuses a run to what the linter pointed at and prints prose;
        /// nothing persisted it, so `verify --all-from-index` reindexed all of `Sources/` and
        /// verified a **different population** than the hop produced. This writes the focused
        /// set to its own file so verify can consume exactly what the loop found.
        @Option(
            name: .long,
            help: """
            Path to a `.pbt/seeds.json`. Filters the index to what the seeds \
            point at — the same focusing `discover --seeds` applies — and writes \
            `.swiftinfer/seed-index.json`, NEVER the conventional index. Consume \
            it with `verify --all-from-index --index-path`.
            """
        )
        public var seeds: String?

        @Flag(
            exclusivity: .chooseLast,
            help: """
            Include `Possible` tier suggestions (score 20–39). When \
            building an index, this defaults ON via the Index pipeline \
            (the index is a recall surface; users filter via \
            `swift-infer query --min-score`). Pass --no-include-possible \
            to force Possible-tier suppression.
            """
        )
        public var includePossible: IncludePossibleFlag?

        @Option(
            name: .long,
            help: """
            Path to a vocabulary file. When omitted, swift-infer \
            falls back to the path in .swiftinfer/config.toml's \
            [discover].vocabularyPath, then to the conventional \
            .swiftinfer/vocabulary.json next to Package.swift.
            """
        )
        public var vocabulary: String?

        @Option(
            name: .long,
            help: """
            Path to a config file. When omitted, swift-infer walks up \
            from the target directory to the package root and looks for \
            .swiftinfer/config.toml.
            """
        )
        public var config: String?

        @Option(
            name: .long,
            help: """
            Comma-separated list of template packs to enable: \
            numeric, serialization, collections, algebraic, concurrency \
            (PRD §20.3). When omitted, all packs are enabled.
            """
        )
        public var packs: String?

        @Option(
            name: .long,
            help: """
            Path to the directory TestLifter scans for tests. When omitted, \
            swift-infer walks up from the --target directory to find \
            Package.swift, then scans <package-root>/Tests/ if it exists.
            """
        )
        public var testDir: String?

        @Flag(
            name: .long,
            help: """
            Report counts without writing the index. Useful for CI \
            dashboards that summarize "what would the index update do" \
            without mutating the persisted state.
            """
        )
        public var dryRun: Bool = false

        @Flag(
            name: .long,
            help: """
            Also record type shapes for types declared in resolved dependencies \
            (.build/checkouts). Off by default: it takes this package's typeShapes \
            from 283 to 2,313 and the index to 3.4 MB, and the index keys on the \
            BARE type name, so a wider population is where a name collision starts \
            to matter. Turn it on when a law's carrier is declared in a dependency \
            — it is what unblocks those declines.
            """
        )
        public var scanDependencies: Bool = false

        @Flag(
            name: .long,
            help: """
            Drop the target's rows that this run didn't find. Without it they are \
            kept as history, and only an older `lastSeenAt` tells a deleted \
            function's row from a current one. Rows of other targets stay, unless \
            their file is gone. A law that also needs a function of another target \
            is dropped too: only verify's scan of all of Sources/ finds those. So is a \
            law whose test is gone from this target, though another target's test \
            states it: indexing that target brings it back.
            """
        )
        public var fresh: Bool = false

        public init() { /* no-op */ }

        public func run() throws {
            let directory = try TargetDirectory.resolve(target)
            // Default to includePossible=true for the index — the index
            // is a recall surface and users filter via
            // `swift-infer query --min-score`. Pass --no-include-possible
            // to override (CLI > config > default precedence per the M2 plan;
            // an explicit flag wins).
            let possible = SettingOverride(includePossible, enabledBy: .includePossible)
            let (_, summary) = try Self.performIndex(
                IndexInputs(
                    scanDirectory: directory,
                    includePossible: possible.resolved(otherwise: true),
                    explicitVocabularyPath: vocabulary.map { URL(fileURLWithPath: $0) },
                    explicitConfigPath: config.map { URL(fileURLWithPath: $0) },
                    explicitTestDirPath: testDir.map { URL(fileURLWithPath: $0) },
                    packsOverride: packs,
                    dryRun: dryRun,
                    // V1.141 — enable interaction-surface indexing: the
                    // interaction discoverer resolves Sources/<target> against
                    // the working directory (matching `directory`'s relative
                    // `Sources/<target>` for the algebraic scan).
                    targetName: target,
                    workingDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
                    seedManifestPath: seeds.map { URL(fileURLWithPath: $0) },
                    scanDependencies: scanDependencies,
                    fresh: fresh
                ),
                diagnostics: PrintDiagnosticOutput()
            )
            print(summary)
        }

        /// V1.42.C.5 — the discover → project → upsert → save pipeline,
        /// hoisted out of `run()`'s instance method into a callable
        /// static so `swift-infer verify` can drive an implicit reindex
        /// on demand when `.swiftinfer/index.json` is missing or stale.
        /// Returns the merged index plus a human-readable summary line;
        /// the caller decides where the summary goes — `index` prints it
        /// to stdout, `verify` routes it to a stderr diagnostic so it
        /// doesn't pollute the verify outcome / JSON stream.
        static func performIndex(
            _ inputs: IndexInputs,
            diagnostics: any DiagnosticOutput
        ) throws -> (index: IndexStore.Index, summary: String) {
            let pass = try runPass(inputs, diagnostics: diagnostics)
            return (pass.index, pass.summary)
        }

        /// `performIndex`, for a caller that also needs the rows this pass found.
        static func runPass(_ inputs: IndexInputs, diagnostics: any DiagnosticOutput) throws -> IndexPass {
            let pipeline = try Discover.collectVisibleSuggestions(
                directory: inputs.scanDirectory,
                diagnostics: diagnostics,
                includePossible: SettingOverride(inputs.includePossible),
                explicitVocabularyPath: inputs.explicitVocabularyPath,
                explicitConfigPath: inputs.explicitConfigPath,
                explicitTestDirectory: inputs.explicitTestDirPath,
                packsOverride: inputs.packsOverride
            )
            let packageRoot = pipeline.packageRoot ?? inputs.scanDirectory
            // Seed focusing reuses `Discover.focus` rather than re-deriving the rule, so
            // `index --seeds` and `discover --seeds` cannot disagree about what a seed selects —
            // which is the whole point of the flag existing.
            let focused = try Self.seedFocused(pipeline, inputs: inputs, diagnostics: diagnostics)
            // Load existing index + decisions (both may be absent on a
            // cold-start run; that's fine — empty values flow through).
            let now = isoTimestampNow()
            // A seed-focused run NEVER writes the conventional path — see
            // `IndexStore.seedFocusedRelativePath` for why sharing one would reintroduce the
            // defect this flag exists to fix.
            let indexPath = inputs.seedManifestPath == nil
                ? IndexStore.defaultPath(for: packageRoot)
                : IndexStore.seedFocusedPath(for: packageRoot)
            let indexLoad = try loadIndex(from: indexPath, now: now, toReplace: !inputs.dryRun)
            let decisionsLoad = DecisionsLoader.load(startingFrom: inputs.scanDirectory)
            replayWarnings(indexLoad.warnings + decisionsLoad.warnings, to: diagnostics)
            let context = SurfaceContext(
                inputs,
                packageRoot: packageRoot,
                testDirectories: pipeline.testDirectories,
                diagnostics: diagnostics
            )
            let algebraic = mergedAlgebraicSurface(
                pipeline: focused,
                into: indexLoad.index,
                decisionsByHash: decisionsByHash(from: decisionsLoad.decisions),
                now: now,
                context: context
            )
            let merged = mergedInteractionSurface(algebraic, inputs: inputs, now: now, context: context)
            if !inputs.dryRun {
                try IndexStore.save(merged.index, to: indexPath)
            }
            let summary = indexSummaryLine(
                merged: merged.index,
                indexPath: indexPath,
                counts: IndexFreshCounts(
                    algebraic: algebraic.freshEntries.count, interaction: merged.interactionCount
                ),
                diff: IndexRunDiff(
                    prior: indexLoad.index,
                    merged: algebraic.index,
                    found: algebraic.freshEntries,
                    dropped: merged.dropped
                ),
                dryRun: inputs.dryRun
            )
            return IndexPass(index: merged.index, summary: summary, found: algebraic.freshEntries)
        }

        /// The index to add to. One that can't be read stops a run that would replace it: it also holds the
        /// rows of other targets, and when each rule was first seen.
        private static func loadIndex(
            from path: URL, now: String, toReplace: Bool
        ) throws -> IndexStore.LoadResult {
            let loaded = IndexStore.load(from: path, nowTimestamp: now)
            if toReplace, loaded.isUnreadable {
                throw UnreadableFileError(problem: loaded.warnings.joined(separator: "\n"))
            }
            return loaded
        }

        // MARK: - V1.43 cleanup helpers — split out of `run()` to
        // keep the body within SwiftLint's function_body_length cap.

        // Internal (not private): `IndexCommand+Projection`'s
        // `interactionEntries` replays interaction-decision load warnings
        // through this same helper across the file boundary.
        static func replayWarnings(
            _ warnings: [String],
            to diagnostics: any DiagnosticOutput
        ) {
            for warning in warnings {
                diagnostics.writeDiagnostic("warning: \(warning)")
            }
        }

        /// Of two records for one suggestion, as after a merge that kept both sides, the newest counts.
        private static func decisionsByHash(from decisions: Decisions) -> [String: DecisionRecord] {
            Dictionary(decisions.records.map { ($0.identityHash, $0) }) { $1.timestamp >= $0.timestamp ? $1 : $0 }
        }

        private static func isoTimestampNow(_ now: Date = Date()) -> String {
            isoTimestamp(from: now)
        }

        static func isoTimestamp(from date: Date) -> String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.string(from: date)
        }
    }
}
