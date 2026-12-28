import Foundation
import SwiftInferCore

/// V1.42.C.1 — suggestion-lookup core of the verify pipeline.
///
/// **Scope.** V1.42.C.1 ships hash-prefix lookup against the existing
/// `IndexStore.Index`. The implicit-reindex behavior the v1.42 plan
/// describes ("if `.swiftinfer/index.json` is missing or stale, verify
/// reindexes on demand before the lookup") **landed in V1.42.C.5** —
/// `SwiftInferCommand.Verify.reindexIfNeeded` rebuilds the conventional
/// index from a whole-`Sources/` discover pass before `resolveIndex`
/// runs. `resolveIndex` itself is unchanged: it still throws
/// `.indexMissing` for an explicit `--index-path` that doesn't exist
/// (an explicit path is used as-is, never auto-rebuilt) and still
/// surfaces `staleWarnings` — but in the default-path flow the reindex
/// pre-step means a missing index is rebuilt rather than fatal.
///
/// **Module-internal vs public.** The lookup helpers are module-internal
/// so the upcoming V1.42.C.2/C.3/C.4 sub-steps can compose them without
/// going through the `Verify` subcommand shell. Tests use `@testable
/// import` to drive them directly.
public enum VerifyHarness {

    /// Result of a successful lookup. Carries the resolved entry plus
    /// any diagnostic warnings (e.g. "index appears stale; consider
    /// running `swift-infer index --target <X>` to refresh") so the
    /// caller can surface them on stderr without mutating stdout.
    public struct LookupResult: Equatable {
        public let entry: SemanticIndexEntry
        public let warnings: [String]

        public init(entry: SemanticIndexEntry, warnings: [String]) {
            self.entry = entry
            self.warnings = warnings
        }
    }

    /// Result of `resolveIndex(...)`. A 3-field struct rather than a
    /// tuple — the `large_tuple` lint rule caps at 2 members.
    public struct ResolvedIndex: Equatable {
        public let index: IndexStore.Index
        public let path: URL
        public let warnings: [String]

        public init(index: IndexStore.Index, path: URL, warnings: [String]) {
            self.index = index
            self.path = path
            self.warnings = warnings
        }
    }

    /// Look up exactly one `SemanticIndexEntry` whose `identityHash`
    /// starts with `hashPrefix`. The match is case-insensitive and
    /// tolerates / strips a leading `0x` on the prefix (so the user
    /// can copy either `"0xBC43"` or `"BC43"` from a discover block).
    ///
    /// **Failure modes:**
    ///   - **No entry matches** → `.suggestionNotFound(prefix:closest:)`
    ///     names the prefix and the 3 lexically-closest hashes so the
    ///     user sees what was nearby.
    ///   - **Multiple entries match** → `.ambiguousPrefix(prefix:matches:)`
    ///     names the matched hashes (up to 5).
    ///   - **Index has zero entries** → `.indexEmpty(path:)`
    ///     instructs the user to run `swift-infer index --target <X>`.
    ///
    /// **Index staleness** is the caller's responsibility — pass
    /// `staleWarnings` through from `resolveIndex(...)`.
    static func lookupSuggestion(
        hashPrefix rawPrefix: String,
        in index: IndexStore.Index,
        target: String? = nil,
        locations: IndexedLocations? = nil,
        staleWarnings: [String] = [],
        indexPath: URL? = nil
    ) throws -> LookupResult {
        if index.entries.isEmpty {
            throw VerifyError.indexEmpty(path: indexPath)
        }
        let normalizedPrefix = normalize(prefix: rawPrefix)
        let candidates = index.entries.filter { entry in
            normalize(hash: entry.identityHash).hasPrefix(normalizedPrefix)
        }
        let hashes = Set(candidates.map(\.identityHash))
        switch hashes.count {
        case 0:
            let closest = nearestEntries(to: normalizedPrefix, in: index.entries, limit: 3)
            throw VerifyError.suggestionNotFound(
                prefix: rawPrefix,
                closest: closest.map(\.identityHash)
            )

        case 1:
            let found = try copy(for: target, among: candidates, locations: locations)
            return LookupResult(entry: found.entry, warnings: staleWarnings + found.warnings)

        default:
            let matched = hashes.sorted().prefix(5)
            throw VerifyError.ambiguousPrefix(prefix: rawPrefix, matches: Array(matched))
        }
    }

    /// The row to verify of the ones that state one law (#747): the one in the target `--target`
    /// names, else the `current` one, saying so.
    ///
    /// Never another target's row when the named one states the law too: the stub would
    /// import the named module, and what it measured would be kept as evidence about the other
    /// target's code. When it doesn't, it can still be the module to import, such as one that
    /// re-exports the row's own: of several rows, the one whose module it re-exports.
    private static func copy(
        for target: String?,
        among copies: [SemanticIndexEntry],
        locations: IndexedLocations?
    ) throws -> (entry: SemanticIndexEntry, warnings: [String]) {
        func targetOf(_ row: SemanticIndexEntry) -> String? { row.target ?? locations?.target(of: row.location) }
        // The stub imports what `--target` names, so it can be a module: `my_core` for `my-core`.
        func moduleOf(_ row: SemanticIndexEntry) -> String? { targetOf(row).map(IndexedLocations.module) }
        guard let chosen = IndexStore.current(among: copies) else { return (copies[0], []) }
        let rows = copies.filter { $0 == chosen || !isHistory($0, since: chosen, in: targetOf($0), locations) }
        guard let target else {
            let others = rows.filter { $0 != chosen }.map { moduleOf($0) ?? $0.location }
            guard !others.isEmpty else { return (chosen, []) }
            return (chosen, [
                "\(chosen.identityHash) is a law in more than one target. Using the one in "
                    + "\(targetOf(chosen) ?? chosen.location). To check another, run `swift-infer verify "
                    + "--suggestion \(chosen.identityHash) --target \(others[0])`"
                    + (others.count > 1 ? " (or \(others.dropFirst().joined(separator: ", ")))." : "."),
            ])
        }
        let name = locations?.targetName(target) ?? target
        let own = rows.first { targetOf($0) == target }
            ?? rows.first { moduleOf($0) == IndexedLocations.module(target) }
            ?? rows.first { targetOf($0) == nil }
            ?? rows.first { locations?.owns(name, $0.location) == true }
        if let own { return (own, []) }
        let exported = rows.count > 1 ? locations?.exportedModules(of: name) ?? [] : []
        let imported = rows.count > 1 ? rows.filter { moduleOf($0).map(exported.contains) ?? false } : rows
        let isStated = locations?.states(chosen.identityHash, in: name) ?? true
        guard imported.count == 1, !isStated else {
            throw VerifyError.notInTarget(
                hash: chosen.identityHash, target: target, others: rows.compactMap(moduleOf),
                toIndex: isStated ? name : nil
            )
        }
        return (imported[0], [
            "\(target) has no row for \(chosen.identityHash). Using the one in "
                + "\(targetOf(imported[0]) ?? imported[0].location), imported through \(target).",
        ])
    }

    /// Whether a row is kept only as history: its target no longer states the law. A row that a
    /// later run didn't update may just not have been looked for, so the code is read again.
    private static func isHistory(
        _ row: SemanticIndexEntry, since current: SemanticIndexEntry, in target: String?, _ locations: IndexedLocations?
    ) -> Bool {
        guard let locations else { return false }
        if locations.isGone(row.location) { return true }
        guard row.lastSeenAt < current.lastSeenAt, let target else { return false }
        return !locations.states(row.identityHash, in: target)
    }

    /// Resolve the on-disk index from an explicit path or the
    /// conventional `<packageRoot>/.swiftinfer/index.json` location.
    ///
    /// **Failure modes:**
    ///   - **Index file doesn't exist** → `.indexMissing(expectedPath:)`.
    ///     In the default-path flow `Verify.reindexIfNeeded` (V1.42.C.5)
    ///     rebuilds the index before this runs, so this throw is
    ///     normally only reached for an explicit `--index-path` that
    ///     doesn't exist (explicit paths are used as-is, never
    ///     auto-rebuilt).
    ///   - **Decode failure** propagates through as diagnostic warnings
    ///     plus an empty index, which then surfaces `.indexEmpty`.
    ///
    /// `staleWarnings` is populated when the index file's mtime is
    /// older than any `.swift` file under `<packageRoot>/Sources/`.
    /// Best-effort — silently returns an empty array on I/O errors.
    static func resolveIndex(
        packageRoot: URL,
        explicitIndexPath: URL?,
        now: String,
        fileSystem: FileSystemReader = DefaultFileSystemReader()
    ) throws -> ResolvedIndex {
        let path = explicitIndexPath ?? IndexStore.defaultPath(for: packageRoot)
        guard fileSystem.fileExists(atPath: path.path) else {
            throw VerifyError.indexMissing(expectedPath: path)
        }
        let loadResult = IndexStore.load(from: path, nowTimestamp: now, fileSystem: fileSystem)
        let staleWarnings: [String]
        if isStale(indexPath: path, packageRoot: packageRoot) {
            staleWarnings = [
                "index at \(path.path) appears stale (some Sources/**.swift mtimes are newer). "
                    + "Consider `swift-infer index --target <X>` to refresh; "
                    + "V1.42.C.1 proceeds with the existing index.",
            ]
        } else {
            staleWarnings = []
        }
        return ResolvedIndex(
            index: loadResult.index,
            path: path,
            warnings: loadResult.warnings + staleWarnings
        )
    }

    // MARK: - Helpers

    /// `0xBC43` and `BC43` both normalize to `"bc43"`.
    private static func normalize(prefix: String) -> String {
        let stripped: String
        if prefix.hasPrefix("0x") || prefix.hasPrefix("0X") {
            stripped = String(prefix.dropFirst(2))
        } else {
            stripped = prefix
        }
        return stripped.lowercased()
    }

    /// `0xBC43359C0574816B` normalizes to `"bc43359c0574816b"`.
    private static func normalize(hash: String) -> String {
        normalize(prefix: hash)
    }

    /// The N entries whose identityHash is lexically closest to
    /// `normalizedPrefix`. Used only in the "no match" error path to
    /// help the user see what was nearby.
    private static func nearestEntries(
        to normalizedPrefix: String,
        in entries: [SemanticIndexEntry],
        limit: Int
    ) -> [SemanticIndexEntry] {
        let scored = entries.map { entry -> (entry: SemanticIndexEntry, distance: Int) in
            let normalized = normalize(hash: entry.identityHash)
            return (entry, sharedPrefixLength(normalized, normalizedPrefix))
        }
        let sorted = scored.sorted(by: byDistanceDescendingThenIdentityHash)
        return sorted.prefix(limit).map(\.entry)
    }

    private static func sharedPrefixLength(_ lhs: String, _ rhs: String) -> Int {
        let pairs = zip(lhs, rhs)
        var count = 0
        for (left, right) in pairs where left == right {
            count += 1
        }
        return count
    }

    /// Best-effort staleness probe: walks `<packageRoot>/Sources/`, returns `true` if any
    /// `.swift` file has an mtime newer than the index file's. V1.42.C.5 made this `internal`
    /// so `Verify.reindexIfNeeded` shares the one staleness definition rather than
    /// re-implementing it.
    ///
    /// **The conservative verdict is kept; the silence is not.** On an I/O error this still
    /// answers `false`, so a transient FS hiccup does not force a reindex — that was the
    /// original intent and it is preserved. What changes is that it now says so.
    ///
    /// The reason the difference matters is what `false` means to the caller: not *"do not
    /// block"* but *"this index is fresh, verify against it"*. A survey then runs on an index
    /// that `IndexStore.upsert` has been accumulating, and reports **the union of every run
    /// that ever happened** — the trap the whole-corpus-survey README names, and the one §6
    /// of `docs/measurements/roadtest-self-dogfood-2026-08-08.md` hit for real: the index was a
    /// week stale at 251 entries against ~123 current picks, and nothing said so.
    ///
    /// Three separate swallows, and the first two decide the whole answer:
    /// the index's own attributes, the `Sources` enumerator, and per-file attributes (which
    /// only cost the one file its chance to mark the index stale, so it is reported as a
    /// count rather than per file).
    ///
    /// - Parameter diagnostic: defaults to a no-op, matching `SeedRestrictionResolver.resolve`
    ///   and `KitEvidenceStore.load`.
    static func isStale(
        indexPath: URL,
        packageRoot: URL,
        diagnostic: (String) -> Void = { _ in /* no-op */ }
    ) -> Bool {
        let fileManager = FileManager.default
        guard let indexAttrs = try? fileManager.attributesOfItem(atPath: indexPath.path),
              let indexMTime = indexAttrs[.modificationDate] as? Date else {
            diagnostic(
                "warning: could not read the modification time of \(indexPath.path), so "
                    + "staleness could not be determined. Treating the index as FRESH — if it "
                    + "is not, this run verifies whatever the index accumulated previously."
            )
            return false
        }
        guard let enumerator = sourceEnumerator(
            packageRoot: packageRoot, fileManager: fileManager, diagnostic: diagnostic
        ) else { return false }
        var unreadable = 0
        for fileURL in stalenessCandidates(enumerator, packageRoot: packageRoot) {
            guard let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path),
                  let modified = attrs[.modificationDate] as? Date else {
                unreadable += 1
                continue
            }
            if modified > indexMTime {
                return true
            }
        }
        if unreadable > 0 {
            diagnostic(
                "warning: \(unreadable) source file(s) had unreadable modification times and "
                    + "could not mark the index stale. The index is reported fresh on the "
                    + "files that COULD be read."
            )
        }
        return false
    }

    /// Every file whose edit can change what the index says: each `.swift` file under `Sources`,
    /// every file of the construction universe a scan of `Sources` builds its table from, and the
    /// manifests that decided which nested packages are in it.
    ///
    /// **The second half is new, and verdicts are why.** With construction facts wired in, a
    /// summary's purity verdict depends on files outside `Sources/` — a custom-path target, a
    /// nested local package the root compiles — because a type declared there can refute a
    /// constructor here. An index judged fresh against `Sources/` alone would keep a verdict its
    /// facts no longer support. A nested package the root does NOT compile is outside the universe
    /// and is not watched; adding the `.package(path:)` that brings it in is a manifest edit, which
    /// is. `ConstructionFactsPipelineTests` pins all three.
    private static func stalenessCandidates(
        _ enumerator: FileManager.DirectoryEnumerator,
        packageRoot: URL
    ) -> [URL] {
        var files: [URL] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            files.append(fileURL)
        }
        let universe = ConstructionUniverse.universe(forScanOf: packageRoot.appendingPathComponent("Sources"))
        return files + universe.members.map(\.url) + universe.manifests
    }

    /// The `Sources` walker, or `nil` with the reason reported.
    ///
    /// Extracted when reporting took `isStale` to 55 lines against the 50-line cap, and it is
    /// a real seam: *can this run look at the sources at all* is a different question from
    /// *are any of them newer than the index*.
    private static func sourceEnumerator(
        packageRoot: URL,
        fileManager: FileManager,
        diagnostic: (String) -> Void
    ) -> FileManager.DirectoryEnumerator? {
        let sourcesRoot = packageRoot.appendingPathComponent("Sources")
        // **`enumerator(at:)` returns non-nil for a directory that does not exist**, so the
        // guard below never fires for the commonest failure — it walks zero files and the
        // caller answers "fresh" having compared nothing. Found by a test written for that
        // guard, which is the direction that matters: the arm was unreachable, not wrong.
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: sourcesRoot.path, isDirectory: &isDirectory)
        guard exists, isDirectory.boolValue else {
            diagnostic(
                "warning: \(sourcesRoot.path) does not exist, so no source file could be "
                    + "compared against the index. Treating the index as FRESH — nothing was "
                    + "actually checked."
            )
            return nil
        }
        guard let enumerator = fileManager.enumerator(
            at: sourcesRoot,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            diagnostic(
                "warning: could not walk \(sourcesRoot.path), so no source file could be "
                    + "compared against the index. Treating the index as FRESH — nothing was "
                    + "actually checked."
            )
            return nil
        }
        return enumerator
    }
}
