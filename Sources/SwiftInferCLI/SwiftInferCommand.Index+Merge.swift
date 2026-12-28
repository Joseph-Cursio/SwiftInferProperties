import Foundation
import SwiftInferCore

// Extracted from `SwiftInferCommand.Index.swift` when recording dependency type shapes (#118) took
// that file past its 400-line cap. The seam is a real one: this is the whole answer to
// *what does one indexing pass merge into the stored index*, and nothing else in the
// parent file asks that question.
extension SwiftInferCommand.Index {

    /// What `mergedAlgebraicSurface` needs about the pass beyond the pipeline itself.
    /// Bundled so the signature stays inside SwiftLint's parameter cap.
    struct SurfaceContext {
        let packageRoot: URL
        let diagnostics: any DiagnosticOutput
        /// #118 — opt-in. See `IndexInputs.scanDependencies` for why the default is off.
        let scanDependencies: Bool
        let includePossible: Bool
        let targets: RowTargets

        /// Read the opt-in off the pass's own inputs, so the flag cannot be dropped on the
        /// way through — the failure would be silent, and it would look like the scan
        /// finding nothing.
        init(
            _ inputs: IndexInputs,
            packageRoot: URL,
            testDirectories: [URL],
            diagnostics: any DiagnosticOutput
        ) {
            self.packageRoot = packageRoot
            self.diagnostics = diagnostics
            self.scanDependencies = inputs.scanDependencies
            self.includePossible = inputs.includePossible
            self.targets = RowTargets(inputs, packageRoot: packageRoot, testDirectories: testDirectories)
        }
    }

    /// Which target each row of one pass belongs to (#747), and which rows the pass would have found.
    struct RowTargets {
        let locations: IndexedLocations
        private let sources: [String]
        private let tests: [String]
        private let named: String?
        private let scanDirectory: URL

        init(_ inputs: IndexInputs, packageRoot: URL, testDirectories: [URL]) {
            locations = IndexedLocations(packageRoot: packageRoot)
            sources = [Self.folder(inputs.scanDirectory)]
            tests = testDirectories.map(Self.folder)
            named = inputs.targetName.map(locations.targetName)
            scanDirectory = inputs.scanDirectory
        }

        /// Read from where the file is, so that `index --target` and verify's scan of all of
        /// `Sources/` agree. `--target`'s own name is for a layout that doesn't say. `nil` for a law
        /// read from a test, which belongs to no target.
        func target(of location: String) -> String? {
            guard let found = locations.target(of: location) else { return isIn(sources, location) ? named : nil }
            // Two targets can be one directory, through a symlink. The scan is of the named one.
            guard let named, named != found, isIn(sources, location),
                  let own = locations.directory(of: named), let directory = locations.directory(of: found),
                  // One directory, named as `A/`, or as `a` on a disk that ignores case.
                  own.standardizedFileURL.path.lowercased() != directory.standardizedFileURL.path.lowercased(),
                  sources == [Self.folder(directory)] else { return found }
            return named
        }

        /// Whether this pass would have found `row` again if the code still stated it. Not a row of
        /// another target that still has the file: a test directory is read only for the laws its
        /// tests state, and a file that two targets share is read here for this one. Nor a law read
        /// from a test, when this pass read functions there and not tests.
        func isScanned(_ row: any IndexRow) -> Bool {
            let isOfTest = row.rowTarget == nil && locations.target(of: row.location) == nil
            guard isIn(isOfTest ? tests : sources + tests, row.location) else { return false }
            guard let target = row.rowTarget, target != named, locations.owns(target, row.location),
                  let directory = locations.directory(of: target)?.standardizedFileURL.path else { return true }
            return (directory + "/").hasPrefix(scanDirectory.standardizedFileURL.path + "/")
        }

        var placement: IndexStore.RowPlacement {
            IndexStore.RowPlacement(
                target: target(of:),
                file: { locations.file(of: $0).map(CurrentFingerprints.resolved) },
                isGone: locations.isGone,
                stillOwns: locations.owns
            )
        }

        private func isIn(_ folders: [String], _ location: String) -> Bool {
            guard let file = locations.file(of: location).map(CurrentFingerprints.resolved) else { return false }
            return folders.contains { file.hasPrefix($0) }
        }

        /// Symlinks resolved, as the scan reports a file under a symlinked target where it really is.
        private static func folder(_ url: URL) -> String {
            CurrentFingerprints.resolved(url.path) + "/"
        }
    }

    /// The same laws where another target states them. `discover` keeps one suggestion per identity,
    /// so a scan of all of `Sources/` has one for a function that two targets each declare, and the
    /// other target's row would go on describing old code.
    static func copiesInOtherTargets(
        of suggestions: [Suggestion],
        among everyCopy: [Suggestion],
        fingerprints: [String: String],
        context: SurfaceContext
    ) -> [Suggestion] {
        func fingerprint(_ suggestion: Suggestion) -> String? {
            SubjectFingerprint.forSuggestion(suggestion, byLocation: fingerprints)
        }
        func target(_ suggestion: Suggestion) -> String? {
            suggestion.evidence.first.flatMap { context.targets.target(of: "\($0.location)") }
        }
        let copies = Dictionary(grouping: everyCopy, by: \.identity).filter { $0.value.count > 1 }
        guard !copies.isEmpty else { return [] }
        return suggestions.flatMap { kept -> [Suggestion] in
            guard let home = target(kept) else { return [] }
            var seen: Set<String> = [home]
            return (copies[kept.identity] ?? []).compactMap { copy in
                var copy = copy
                // `everyCopy` is from before evidence was read. Evidence is about a body, so it
                // counts for this copy too where the body is the same.
                if let body = fingerprint(copy), body == fingerprint(kept) { copy.score = kept.score }
                let isVisible = context.includePossible || copy.score.isVisibleByDefault
                    || Refutability.isWorthSurfacingBelowCut(copy)
                guard copy.score.tier != .suppressed, isVisible, let other = target(copy),
                      seen.insert(other).inserted else { return nil }
                return copy
            }
        }
    }

    /// Merge one pass's **algebraic surface** into the existing index — the three things a
    /// scan learns and verify later needs, kept together because they are one fact about one
    /// pass and were drifting apart as separate statements.
    ///
    /// Returns the fresh entries alongside the merged index so the caller can still diff
    /// against the prior one; the diff is a reporting concern, not a merging one.
    static func mergedAlgebraicSurface(
        pipeline: SwiftInferCommand.Discover.PipelineResult,
        into existing: IndexStore.Index,
        decisionsByHash: [String: DecisionRecord],
        now: String,
        context: SurfaceContext
    ) -> (index: IndexStore.Index, freshEntries: [SemanticIndexEntry]) {
            // Project Suggestions → SemanticIndexEntry. Fresh `firstSeenAt` is `now` for new
            // entries; `IndexStore.upsert` preserves the prior one for already-known entries.
            // The fingerprints come from THIS pass's summaries, so an entry always records
            // the body as of the scan that wrote it — which is what lets verify stamp its
            // evidence with the code it ran against.
        let fingerprintsByLocation = SubjectFingerprint.byLocation(pipeline.summaries)
        let copies = copiesInOtherTargets(
            of: pipeline.suggestions,
            among: pipeline.everyCopy,
            fingerprints: fingerprintsByLocation,
            context: context
        )
        let freshEntries = (pipeline.suggestions + copies).map { suggestion in
            var entry = buildEntry(
                from: suggestion,
                decisionsByHash: decisionsByHash,
                now: now,
                typeShapesByName: pipeline.typeShapesByName,
                fingerprintsByLocation: fingerprintsByLocation
            )
            entry.target = context.targets.target(of: entry.location)
            return entry
        }
            // WS-6 Slice 2 — the whole-module shape universe, not just per-entry carrier shapes,
            // so verify can build a `GeneratorResolver` over every scanned type and recursively
            // derive nested custom-type carriers.
            // #118 — types a law's signature reaches but this package does not declare.
            // `FunctionSummary` was the largest carrier-decline bucket in the whole-corpus
            // survey purely because two of its initializer parameters are declared in a
            // dependency, and the scan reads only the package's own `Sources/`.
        let ownShapes = pipeline.typeShapesByName.mapValues {
            IndexedTypeShape(from: $0, constantDefaults: pipeline.constantDefaultsByType[$0.name] ?? [:])
        }
        let merged = context.scanDependencies
            ? DependencyTypeShapes.merging(
                shapes: ownShapes,
                sourceFiles: pipeline.sourceFileByTypeName,
                localTypeNames: Set(pipeline.typeShapesByName.keys),
                packageRoot: context.packageRoot,
                diagnostics: context.diagnostics
            )
            : (shapes: ownShapes, sourceFiles: pipeline.sourceFileByTypeName)
        let freshShapes = merged.shapes
        let freshSourceFiles = merged.sourceFiles
        return (
            IndexStore.upsert(
                freshEntries,
                into: existing,
                at: now,
                typeShapes: freshShapes,
                    // Declaration sites for every type this pass saw, so verify can resolve the
                    // module of a type that appears in a law's signature but not on its entry.
                sourceFiles: freshSourceFiles,
                placement: context.targets.placement
            ),
            freshEntries
        )
    }
}
