import Foundation
import SwiftInferCore

/// A row of the index, of either surface, as the merge sees it: one law in one target.
protocol IndexRow {
    var identityHash: String { get }
    /// `nil` when the row doesn't say.
    var rowTarget: String? { get }
    var location: String { get }
    var lastSeenAt: String { get }

    func updated(from other: Self) -> Self
}

extension SemanticIndexEntry: IndexRow {
    var rowTarget: String? { target }
}

extension InteractionIndexEntry: IndexRow {
    var rowTarget: String? { moduleName }
}

extension IndexStore {

    /// What the merge asks about a stored row's file. The defaults answer without a disk.
    struct RowPlacement {
        /// The target a location is in, for a row that doesn't record one.
        var target: (String) -> String? = { _ in nil }
        /// The file a location names, where it is now.
        var file: (String) -> String? = { VerifyTargetInference.sourcePath(from: $0) }
        /// Whether the file is gone, so that its law may be the one found in another target now.
        var isGone: (String) -> Bool = { _ in false }
        /// Whether the target a row names still has the file at the row's location.
        var stillOwns: (_ target: String, _ location: String) -> Bool = { _, _ in false }
    }

    /// The index after a run found `freshEntries`. **One row per target and law** (#747): the
    /// identity hash doesn't name the target, so two targets that each declare the same function
    /// share it, and keyed by the hash alone the second run overwrote the first one's row.
    ///
    /// A row found again keeps its `firstSeenAt` and takes the rest from this run
    /// (`updated(from:)`). A row not found again is **kept**, as history: `index --fresh` is what
    /// drops those (`droppingUnfound`). Sorted by hash, then target, so the file diffs cleanly.
    static func upsert(
        _ freshEntries: [SemanticIndexEntry],
        into existing: Index,
        at runTimestamp: String,
        typeShapes freshShapes: [String: IndexedTypeShape] = [:],
        sourceFiles freshSourceFiles: [String: String] = [:],
        placement: RowPlacement = RowPlacement()
    ) -> Index {
        // Mutate a copy; never rebuild field-by-field. A field added to `Index` later would be
        // silently dropped here — its initialiser has defaults, so the omission compiles.
        var updated = existing
        updated.updatedAt = runTimestamp
        updated.entries = merged(freshEntries, into: existing.entries, placement: placement)
        // WS-6 Slice 2 — the current scan is authoritative for shapes it
        // rediscovered; keep any prior shapes it didn't (mirrors the
        // keep-historical-entries policy). Default empty map → shapes unchanged,
        // so existing callers/tests that don't pass shapes lose nothing.
        updated.typeShapes.merge(freshShapes) { _, fresh in fresh }
        // Same policy for declaration sites, and it matters more here than for shapes: indexing
        // is per-target, so a law in target A over a type declared in target B can only resolve
        // if B's rows SURVIVE A's run. Replacing rather than merging would make the import fix
        // work only for whichever target was indexed last.
        updated.sourceFileByTypeName.merge(freshSourceFiles) { _, fresh in fresh }
        return updated
    }

    /// V1.141 — the same merge for the interaction surface's rows. The algebraic `entries` and
    /// `typeShapes` are carried through unchanged, so this composes after `upsert` in one pass.
    static func upsertInteraction(
        _ freshEntries: [InteractionIndexEntry],
        into existing: Index,
        at runTimestamp: String,
        placement: RowPlacement = RowPlacement()
    ) -> Index {
        var updated = existing
        updated.updatedAt = runTimestamp
        updated.interactionEntries = merged(freshEntries, into: existing.interactionEntries, placement: placement)
        return updated
    }

    private static func merged<Row: IndexRow>(
        _ fresh: [Row], into existing: [Row], placement: RowPlacement
    ) -> [Row] {
        var rows = Dictionary(grouping: existing, by: \.identityHash)
        var unmatched: [Row] = []
        for row in lastPerTarget(fresh) {
            let copies = rows[row.identityHash] ?? []
            if let index = indexOfPrior(of: row, among: copies, placement: placement) {
                rows[row.identityHash]?[index] = copies[index].updated(from: row)
            } else {
                unmatched.append(row)
            }
        }
        // Last, so that a function which moved here can't take the row of one this run also found.
        for row in unmatched {
            if let index = rows[row.identityHash]?.firstIndex(where: { placement.isGone($0.location) }),
               let moved = rows[row.identityHash]?[index] {
                rows[row.identityHash]?[index] = moved.updated(from: row)
            } else {
                rows[row.identityHash, default: []].append(row)
            }
        }
        return rows.values.flatMap(\.self).sorted {
            ($0.identityHash, $0.rowTarget ?? "", $0.location) < ($1.identityHash, $1.rowTarget ?? "", $1.location)
        }
    }

    /// `fresh` with one row for each law in each target. Interaction discovery can find one reducer
    /// twice: once for each type that has its state's name, or for each branch of an `#if`.
    private static func lastPerTarget<Row: IndexRow>(_ fresh: [Row]) -> [Row] {
        let last = Dictionary(
            fresh.enumerated().map { ([$0.element.identityHash, $0.element.rowTarget], $0.offset) }
        ) { _, later in later }
        return last.values.sorted().map { fresh[$0] }
    }

    /// Which stored row a law found by this run is: its own target's; else one that names no
    /// target, as before targets were recorded; else one in the same file, whose target was renamed.
    /// Two targets can also share a file through a symlink, and there each keeps its row. A law
    /// that names no target, such as one read from a test, is any target's row in the same file.
    private static func indexOfPrior<Row: IndexRow>(
        of row: Row, among copies: [Row], placement: RowPlacement
    ) -> Int? {
        guard !copies.isEmpty else { return nil }
        // What a row records comes before what its location says: two copies can be in one file.
        if let known = row.rowTarget, let index = copies.firstIndex(where: { $0.rowTarget == known }) { return index }
        func unnamed(in target: String?) -> Int? {
            copies.firstIndex { $0.rowTarget == nil && placement.target($0.location) == target }
        }
        if let index = row.rowTarget.flatMap(unnamed) ?? unnamed(in: nil) { return index }
        guard let file = placement.file(row.location) else { return nil }
        return copies.firstIndex { copy in
            guard placement.file(copy.location) == file else { return false }
            guard row.rowTarget != nil, let target = copy.rowTarget else { return true }
            return !placement.stillOwns(target, copy.location)
        }
    }

    // MARK: - Readers that want one row per law

    /// The row to use for a law that several targets state: the one seen last, and the first of
    /// those a single run saw. Evidence and decisions are kept per law, not per target.
    static func current<Row: IndexRow>(among copies: [Row]) -> Row? {
        copies.max { $0.lastSeenAt < $1.lastSeenAt }
    }

    /// One row for each law, in the rows' order: the `current` one.
    static func onePerLaw<Row: IndexRow>(_ rows: [Row]) -> [Row] {
        let copies = Dictionary(grouping: rows, by: \.identityHash)
        var seen: Set<String> = []
        return rows.compactMap { row in
            seen.insert(row.identityHash).inserted ? current(among: copies[row.identityHash] ?? []) : nil
        }
    }

    /// One row for each law, with its earliest `firstSeenAt`, for a reader that asks when a law was
    /// first proposed.
    static func firstSightings(_ rows: [SemanticIndexEntry]) -> [SemanticIndexEntry] {
        Dictionary(grouping: rows, by: \.identityHash).values
            .compactMap { copies in copies.min { $0.firstSeenAt < $1.firstSeenAt } }
            .sorted { $0.identityHash < $1.identityHash }
    }

    /// `entries` in the order a survey runs them. Evidence is kept per law and the last record
    /// wins, so among rows that share a hash the `current` one goes last.
    static func surveyOrder(_ entries: [SemanticIndexEntry]) -> [SemanticIndexEntry] {
        let copies = Dictionary(grouping: entries, by: \.identityHash)
        var seen: Set<String> = []
        return entries.flatMap { entry -> [SemanticIndexEntry] in
            guard seen.insert(entry.identityHash).inserted else { return [] }
            let rows = copies[entry.identityHash] ?? []
            guard let current = current(among: rows), rows.count > 1 else { return rows }
            return rows.filter { $0 != current } + [current]
        }
    }
}
