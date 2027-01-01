import Foundation
import SwiftInferCore

/// V1.33.B — JSON-backed persistence for the SemanticIndex
/// (PRD §20.1). Mirrors the `DecisionsLoader` shape (load /
/// `Result`-bundled warnings / explicit-vs-implicit-path resolution +
/// write/atomic) so the two store layers stay consistent.
///
/// **Schema versioning.** Every persisted index carries an explicit
/// `schemaVersion: Int = 1` from v1.33. Future versions detect older
/// values and migrate; the v1 format is forward-stable.
///
/// **Why JSON not SQLite.** PRD §20.1 sketches SQLite. v1.33 ships
/// JSON because the storage format is implementation detail and JSON
/// keeps scope contained (no new dependency, no schema-migration
/// design upfront). SQLite is a non-breaking format-swap for a future
/// cycle when query complexity warrants it.
public enum IndexStore {

    /// Conventional path beneath `<package-root>/.swiftinfer/`.
    public static let conventionalRelativePath = ".swiftinfer/index.json"

    /// Where a **seed-focused** index goes — deliberately NOT the conventional path.
    ///
    /// The two are different populations answering different questions: the conventional
    /// index is everything discovery found under `Sources/`, this one is only what the
    /// linter's seeds pointed at. Sharing a path would let a `verify --all-from-index` run
    /// silently answer about whichever was written last, which is how the loop came to
    /// verify a population its own earlier stage never produced.
    ///
    /// `verify --index-path` consumes this and, by design, **never auto-rebuilds** an
    /// explicit path — so a stale seed index stays visibly stale rather than being quietly
    /// replaced by a whole-`Sources/` scan.
    public static let seedFocusedRelativePath = ".swiftinfer/seed-index.json"

    /// Path for a seed-focused index beneath `packageRoot`.
    public static func seedFocusedPath(for packageRoot: URL) -> URL {
        packageRoot.appendingPathComponent(seedFocusedRelativePath)
    }

    /// Current schema version. Increment on backward-incompatible
    /// schema changes; pre-existing v1 files implicitly map to 1 when
    /// the field is absent.
    ///
    /// **History.** v1 = v1.33 initial format. v2 = v1.47 — adds the
    /// optional `typeShape: IndexedTypeShape?` field on
    /// `SemanticIndexEntry`. v3 = v1.49 — adds the optional
    /// `secondaryFunctionName: String?` field on `SemanticIndexEntry`
    /// for non-curated round-trip pair derivation. v4 = WS-6 — adds the
    /// optional `typeShapes: [String: IndexedTypeShape]` map on the `Index`
    /// root (the whole-module shape universe for recursive verify-time
    /// derivation). v5 = V1.141 — adds the optional `interactionEntries:
    /// [InteractionIndexEntry]` array on the `Index` root (the
    /// interaction-surface index rows: reducer / MVVM invariant families).
    /// Every bump is backward-compatible (`decodeIfPresent`), so v1–v4
    /// files decode cleanly into v5 — the version bump on the wrapping
    /// `Index` is informational only.
    ///
    /// Since #747 a hash can appear once for each target. A `swift-infer` from before that reads such
    /// a file, but its `index` crashes on it: delete the file before going back to one.
    public static let currentSchemaVersion: Int = 5

    /// The on-disk index value. Encoded as JSON with stable key
    /// ordering (alphabetical) + pretty-printing so diffs are clean
    /// across runs. Entries are sorted by `identityHash`, then target, to make
    /// version-control diffs minimal.
    private enum IndexCodingKeys: String, CodingKey {
        case schemaVersion, updatedAt, entries, typeShapes, interactionEntries
        case sourceFileByTypeName
    }

    public struct Index: Codable, Sendable, Equatable {
        public var schemaVersion: Int
        public var updatedAt: String
        public var entries: [SemanticIndexEntry]

        /// WS-6 Slice 2 — the whole-module shape universe, keyed by bare type
        /// name. Lets `verify` build a `GeneratorResolver` over every scanned
        /// type and recursively derive a carrier whose members / init-params are
        /// nested custom types (the per-entry `typeShape` only carries the
        /// carrier's own shape, not its dependencies). Absent in v1–v3 files →
        /// decodes to `[:]` (back-compat), so an un-reindexed project simply
        /// gets no recursion until its next `index` run.
        public var typeShapes: [String: IndexedTypeShape]

        /// V1.141 — the interaction-surface index rows (reducer / MVVM
        /// invariant families). Parallel to `entries` (the algebraic
        /// surface) rather than merged into it, because
        /// `InteractionIndexEntry` and `SemanticIndexEntry` carry disjoint
        /// column sets. Absent in v1–v4 files → decodes to `[]`
        /// (back-compat), so an un-reindexed project simply has no
        /// interaction rows until its next `index` run.
        public var interactionEntries: [InteractionIndexEntry]

        /// Where each type is **declared**, keyed by bare type name — the fact verify needs to
        /// resolve which module to import for a type it did not get from the entry itself.
        ///
        /// The stub `@testable`-imports the module the *function* lives in, which is not enough:
        /// a law over `f(_ s: FunctionSummary)` names a type from another module, `@testable
        /// import` does not re-export, and the build fails. Measured 2026-08-03, **37 of 126**
        /// `predicate` entries failed exactly that way.
        ///
        /// Paths rather than module names, deliberately. A path is what the scan actually
        /// observed; the module is derived from it at verify time by
        /// `VerifyTargetInference.module(forLocation:packageRoot:)`, which already owns every
        /// rule about which layouts can be resolved and which are declined. Storing a module here
        /// would fork that judgement across two places and freeze it at index time, when the
        /// package root the answer depends on is not necessarily the one verify will use.
        ///
        /// Absent in v1–v5 files → decodes to `[:]`, so an un-reindexed project keeps today's
        /// behaviour exactly and gains the imports on its next `index` run.
        public var sourceFileByTypeName: [String: String]

        public init(
            updatedAt: String,
            entries: [SemanticIndexEntry],
            schemaVersion: Int = IndexStore.currentSchemaVersion,
            typeShapes: [String: IndexedTypeShape] = [:],
            interactionEntries: [InteractionIndexEntry] = [],
            sourceFileByTypeName: [String: String] = [:]
        ) {
            self.schemaVersion = schemaVersion
            self.updatedAt = updatedAt
            self.entries = entries
            self.typeShapes = typeShapes
            self.interactionEntries = interactionEntries
            self.sourceFileByTypeName = sourceFileByTypeName
        }

        /// Custom decode so v1–v4 files (no `typeShapes` / `interactionEntries`
        /// key) load cleanly. `schemaVersion` / `updatedAt` / `entries` are
        /// always present; `typeShapes` and `interactionEntries` are
        /// optional-with-default. `encode(to:)` stays synthesized.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: IndexCodingKeys.self)
            schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
            updatedAt = try container.decode(String.self, forKey: .updatedAt)
            entries = try container.decode([SemanticIndexEntry].self, forKey: .entries)
            typeShapes = try container.decodeIfPresent(
                [String: IndexedTypeShape].self, forKey: .typeShapes
            ) ?? [:]
            interactionEntries = try container.decodeIfPresent(
                [InteractionIndexEntry].self, forKey: .interactionEntries
            ) ?? []
            sourceFileByTypeName = try container.decodeIfPresent(
                [String: String].self, forKey: .sourceFileByTypeName
            ) ?? [:]
        }

        /// Empty index with the current run timestamp.
        public static func empty(at timestamp: String) -> Self {
            Self(updatedAt: timestamp, entries: [])
        }
    }

    /// Result of a `load(...)` call. Mirrors `DecisionsLoader.Result`:
    /// always returns a usable `Index` (`.empty(at:)` when the file is
    /// missing or malformed) plus a warnings array surfaced to stderr
    /// by the caller.
    public struct LoadResult: Equatable {
        public let index: Index
        public let warnings: [String]
        public let path: URL?

        /// Whether there is a file that couldn't be read, so that `index` is empty for that reason.
        public let isUnreadable: Bool

        public init(index: Index, warnings: [String], path: URL?, isUnreadable: Bool = false) {
            self.index = index
            self.warnings = warnings
            self.path = path
            self.isUnreadable = isUnreadable
        }
    }

    // MARK: - Load

    /// Loads the SemanticIndex at `path`; a missing file yields an empty index stamped `nowTimestamp`.
    public static func load(
        from path: URL,
        nowTimestamp: String,
        fileSystem: FileSystemReader = DefaultFileSystemReader()
    ) -> LoadResult {
        guard fileSystem.fileExists(atPath: path.path) else {
            return LoadResult(
                index: .empty(at: nowTimestamp),
                warnings: [],
                path: path
            )
        }
        do {
            let data = try fileSystem.contents(of: path)
            let decoded = try canonicalDecoder.decode(Index.self, from: data)
            return LoadResult(index: decoded, warnings: [], path: path)
        } catch let error as DecodingError {
            return LoadResult(
                index: .empty(at: nowTimestamp),
                warnings: ["could not decode index at \(path.path): \(error.localizedDescription)"],
                path: path,
                isUnreadable: true
            )
        } catch {
            return LoadResult(
                index: .empty(at: nowTimestamp),
                warnings: ["could not read index at \(path.path): \(error.localizedDescription)"],
                path: path,
                isUnreadable: true
            )
        }
    }

    /// Conventional path beneath `packageRoot`.
    public static func defaultPath(for packageRoot: URL) -> URL {
        packageRoot.appendingPathComponent(conventionalRelativePath)
    }

    /// The index of the package that `directory` is in. `nil` outside a package, and when none was built yet.
    static func existingPath(
        startingFrom directory: URL,
        fileSystem: FileSystemReader = DefaultFileSystemReader()
    ) -> URL? {
        DirectoryAncestors.packageRoot(above: directory, fileSystem: fileSystem)
            .map(defaultPath(for:))
            .flatMap { fileSystem.fileExists(atPath: $0.path) ? $0 : nil }
    }

    // MARK: - Save

    /// Write `index` to `path` atomically. Creates the parent directory
    /// chain (`.swiftinfer/`) if needed.
    public static func save(_ index: Index, to path: URL) throws {
        let data = try canonicalEncoder.encode(index)
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: path, options: .atomic)
    }

    // MARK: - Encoders

    /// Stable JSON encoder: sorted keys + pretty-printing so the file
    /// diffs cleanly across runs and ISO8601 dates parse on every
    /// platform.
    private static let canonicalEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return encoder
    }()

    private static let canonicalDecoder = JSONDecoder()
}
