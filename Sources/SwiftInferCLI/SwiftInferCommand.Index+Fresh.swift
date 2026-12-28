import Foundation
import SwiftInferCore

/// `index --fresh` (#747) — an index of what the code states now, not of every run so far.
extension SwiftInferCommand.Index {

    /// What makes two rows the same one.
    struct RowKey: Hashable {
        let identityHash: String
        let target: String?

        init(_ row: any IndexRow) {
            self.init(identityHash: row.identityHash, target: row.rowTarget)
        }

        init(identityHash: String, target: String?) {
            self.identityHash = identityHash
            self.target = target
        }
    }

    struct MergedSurfaces {
        let index: IndexStore.Index
        let interactionCount: Int
        /// `nil` without `--fresh`.
        let dropped: IndexDroppedCounts?
    }

    /// The interaction surface (reducer / MVVM invariant families) merged in after the algebraic one,
    /// and then, for `--fresh`, both without what this pass didn't find. Only `index --target` scans
    /// for it: verify's reindex names no target.
    static func mergedInteractionSurface(
        _ algebraic: (index: IndexStore.Index, freshEntries: [SemanticIndexEntry]),
        inputs: IndexInputs,
        now: String,
        context: SurfaceContext
    ) -> MergedSurfaces {
        let interaction = interactionEntries(
            for: inputs, now: now, targets: context.targets, diagnostics: context.diagnostics
        )
        let merged = IndexStore.upsertInteraction(
            interaction ?? [], into: algebraic.index, at: now, placement: context.targets.placement
        )
        guard inputs.fresh else {
            return MergedSurfaces(index: merged, interactionCount: interaction?.count ?? 0, dropped: nil)
        }
        let kept = droppingUnfound(
            merged, algebraic: algebraic.freshEntries, interaction: interaction, context: context
        )
        return MergedSurfaces(
            index: kept,
            interactionCount: interaction?.count ?? 0,
            dropped: IndexDroppedCounts(from: merged, to: kept)
        )
    }

    /// `index` without the rows this pass didn't find: those in a file it scanned, and those whose
    /// file is gone. Another target's rows stay, since it wasn't asked about them. A law over
    /// functions of two targets goes too, though the code still states it: only verify's scan of all
    /// of `Sources/` finds one. So does a law whose test is gone from this target, though another
    /// target's test may state it: such a law has one row. `interaction` is `nil` when that surface
    /// wasn't scanned, and then keeps its rows whose file is there.
    static func droppingUnfound(
        _ index: IndexStore.Index,
        algebraic: [SemanticIndexEntry],
        interaction: [InteractionIndexEntry]?,
        context: SurfaceContext
    ) -> IndexStore.Index {
        func isUnfound(_ row: any IndexRow, among found: Set<RowKey>) -> Bool {
            // A law found without a target may have updated a row that has one.
            !found.contains(RowKey(row))
                && !found.contains(RowKey(identityHash: row.identityHash, target: nil))
                && (context.targets.isScanned(row) || context.targets.locations.isGone(row.location))
        }
        let laws = Set(algebraic.map(RowKey.init))
        let invariants = interaction.map { Set($0.map(RowKey.init)) }
        var updated = index
        updated.entries.removeAll { isUnfound($0, among: laws) }
        updated.interactionEntries.removeAll { row in
            invariants.map { isUnfound(row, among: $0) } ?? context.targets.locations.isGone(row.location)
        }
        return updated
    }
}
