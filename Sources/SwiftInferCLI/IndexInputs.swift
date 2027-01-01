import Foundation
import SwiftInferCore

/// What one indexing pass made, from `Index.runPass`.
struct IndexPass {
    /// The merged index, other targets' rows included.
    let index: IndexStore.Index
    let summary: String
    /// The algebraic rows that this pass found.
    let found: [SemanticIndexEntry]
}

/// V1.42.C.5 — inputs to `Index.performIndex`. Bundled into one struct
/// (rather than a 7-parameter function) so the static reindex entry
/// point stays under SwiftLint's `function_parameter_count` cap. At
/// file scope, mirroring `IndexRunDiff`, for the `nesting`-rule reason.
struct IndexInputs {
    /// Discover root: `Sources/<target>` for `swift-infer index`, the
    /// whole `<packageRoot>/Sources` for verify's reindex-on-demand.
    let scanDirectory: URL
    let includePossible: Bool
    let explicitVocabularyPath: URL?
    let explicitConfigPath: URL?
    let explicitTestDirPath: URL?
    let packsOverride: String?
    let dryRun: Bool
    /// V1.141 — the bare `--target` name, present only on the single-target
    /// `index --target` path. `nil` on verify's whole-`Sources` reindex,
    /// where interaction-surface indexing is skipped (the interaction
    /// discoverer takes a target name + working directory, not a raw
    /// directory).
    let targetName: String?
    /// V1.149 — path to a `.pbt/seeds.json`. When present the index is FILTERED to what
    /// the seeds point at and written to `IndexStore.seedFocusedPath`, never the
    /// conventional one.
    let seedManifestPath: URL?
    /// V1.141 — working directory the interaction discoverer resolves
    /// `Sources/<target>` against. `nil` alongside `targetName`.
    let workingDirectory: URL?
    /// #118 — also record shapes for types declared in resolved dependencies.
    ///
    /// **Off by default, and the default is the decision.** Recording them takes this
    /// package's `typeShapes` from 283 to 2,313 and the index to 3.4 MB, and the index keys
    /// on the BARE type name, so a wider population is exactly how a name collision starts
    /// mattering. The issue that asked for this left "whether recording dependency-module
    /// shapes is even wanted" explicitly undecided; opting in per run answers it per run.
    ///
    /// The cost of leaving it off is stated rather than hidden: the 32 `FunctionSummary`
    /// carrier declines it removes stay declined without the flag.
    let scanDependencies: Bool
    /// #747 — drop the rows this scan looked for and didn't find, which are otherwise kept as history.
    let fresh: Bool

    init(
        scanDirectory: URL,
        includePossible: Bool,
        explicitVocabularyPath: URL?,
        explicitConfigPath: URL?,
        explicitTestDirPath: URL?,
        packsOverride: String?,
        dryRun: Bool,
        targetName: String? = nil,
        workingDirectory: URL? = nil,
        seedManifestPath: URL? = nil,
        scanDependencies: Bool = false,
        fresh: Bool = false
    ) {
        self.scanDirectory = scanDirectory
        self.includePossible = includePossible
        self.explicitVocabularyPath = explicitVocabularyPath
        self.explicitConfigPath = explicitConfigPath
        self.explicitTestDirPath = explicitTestDirPath
        self.packsOverride = packsOverride
        self.dryRun = dryRun
        self.seedManifestPath = seedManifestPath
        self.targetName = targetName
        self.workingDirectory = workingDirectory
        self.scanDependencies = scanDependencies
        self.fresh = fresh
    }
}
