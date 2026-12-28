import Foundation
import SwiftInferCore

/// V1.141 — freshly-discovered row counts for the run summary, bundled so
/// `indexSummaryLine` stays within SwiftLint's `function_parameter_count`
/// cap. `algebraic` = `Suggestion` rows, `interaction` = reducer / MVVM
/// invariant rows.
struct IndexFreshCounts {
    let algebraic: Int
    let interaction: Int
}

/// How many rows `--fresh` dropped, apart, since the summary's other counts are algebraic rows.
struct IndexDroppedCounts {
    let algebraic: Int
    let interaction: Int

    init(from merged: IndexStore.Index, to kept: IndexStore.Index) {
        algebraic = merged.entries.count - kept.entries.count
        interaction = merged.interactionEntries.count - kept.interactionEntries.count
    }

    var clause: String {
        ", \(algebraic) dropped" + (interaction > 0 ? " + \(interaction) interaction invariant(s) dropped" : "")
    }
}

/// Diff between a freshly-discovered entry set and the prior on-disk
/// index. At file scope (rather than nested under `Index`) to keep
/// the type hierarchy within SwiftLint's `nesting` rule.
struct IndexRunDiff {
    let priorCount: Int
    let newCount: Int
    let updatedCount: Int
    /// `nil` without `--fresh`, which is what drops rows.
    let dropped: IndexDroppedCounts?

    /// Counted in rows of the algebraic surface: a merge only ever adds, so what it added is new, and
    /// every other law this run found updated the row that was there.
    init(
        prior: IndexStore.Index, merged: IndexStore.Index, found: [SemanticIndexEntry], dropped: IndexDroppedCounts?
    ) {
        priorCount = prior.entries.count
        newCount = merged.entries.count - prior.entries.count
        updatedCount = Set(found.map(SwiftInferCommand.Index.RowKey.init)).count - newCount
        self.dropped = dropped
    }

    var clause: String {
        "\(newCount) new, \(updatedCount) updated" + (dropped?.clause ?? "")
    }
}

/// Build the human-readable index-run summary. V1.42.C.5 split this out
/// of the old `reportAndPersist` (which also did the write + `print`):
/// `Index.performIndex` now owns the write and returns this string, so
/// the caller picks the sink (`index` → stdout, `verify` → stderr). At
/// file scope, mirroring `IndexRunDiff` / `IndexInputs`.
func indexSummaryLine(
    merged: IndexStore.Index,
    indexPath: URL,
    counts: IndexFreshCounts,
    diff: IndexRunDiff,
    dryRun: Bool
) -> String {
    let interactionClause = counts.interaction > 0
        ? " + \(counts.interaction) interaction invariant(s)"
        : ""
    if dryRun {
        return "Indexed \(counts.algebraic) suggestion(s)\(interactionClause) "
            + "(\(diff.clause); "
            + "prior index had \(diff.priorCount); --dry-run, no write)"
    }
    return "Indexed \(counts.algebraic) suggestion(s)\(interactionClause) → \(indexPath.path) "
        + "(\(diff.clause); "
        + "total entries \(merged.entries.count))"
}
