import Foundation
import SwiftInferCore

/// A `.swiftinfer/` JSON artifact: something the tool writes on an explicit
/// user gesture and reads back on a later run.
///
/// Five of these exist, and before this protocol each carried its own copy of
/// the same ~155-line loader — `BaselineLoader`, `DecisionsLoader`,
/// `VerifyEvidenceStore`, and the two `Interaction*` twins. The copies were
/// deliberate and said so: `BaselineLoader.write` was documented as using the
/// *"Same canonical JSON encoder as `DecisionsLoader`'s persistence path"* and
/// `defaultPath(for:)` as one that *"mirrors the M6.1
/// `DecisionsLoader.defaultPath(for:)`"*. Five files agreeing by hand is a
/// claim nothing checks; the encoder settings, the walk-up, the
/// missing-vs-malformed split and the schema-version warning are now one
/// implementation that cannot drift apart.
///
/// What genuinely differed was five values, and they are exactly the
/// requirements below.
///
/// ## This reverses a decision that was written down
///
/// `VerifyEvidenceStore` argued the opposite in its own doc comment, and the
/// argument deserves restating rather than deleting: it was *"deliberately a
/// near-clone of `DecisionsLoader` rather than a shared generic"*, because
/// *"the project keeps `ConfigLoader` / `DecisionsLoader` / `VocabularyLoader`
/// as parallel concrete loaders, and a verify-evidence file is a distinct
/// artifact with its own lifecycle."*
///
/// Both halves are answered rather than overruled. **The lifecycles stay
/// distinct** — each artifact keeps its own type, its own conventional path,
/// its own noun in warnings, and its own `Result` with the field name its
/// callers read; what is shared is the file mechanics, which never differed.
/// **The cited precedent is narrower than it reads**: `ConfigLoader` and
/// `VocabularyLoader` are not artifacts of this shape at all — one parses TOML
/// config, the other owns `FileSystemReader` itself — so the parallel-loaders
/// convention was really about `DecisionsLoader` and its copies, which is the
/// duplication rather than a reason for it.
///
/// What changed since is arithmetic: the two loaders became five, and the
/// comments began asserting agreement between files that nothing checked.
public protocol JSONArtifact: Codable, Equatable, Sendable {
    /// Returned whenever the file is absent or unreadable. Loading never
    /// panics — a missing artifact is the normal first-run state.
    static var empty: Self { get }

    /// The newest schema this build understands.
    static var currentSchemaVersion: Int { get }

    /// The schema the file on disk was written with.
    var schemaVersion: Int { get }

    /// How this artifact is named in warnings — `baseline`,
    /// `interaction-decisions`. Distinct from the filename because the
    /// messages are asserted verbatim by tests and read by users.
    static var artifactNoun: String { get }

    /// Path beneath the package root, e.g. `.swiftinfer/baseline.json`.
    static var conventionalRelativePath: String { get }

    /// Records of the file that this build can't read, which a write puts back as they were.
    var unreadRecords: [UnreadRecord] { get }
}

/// The canonical coder pair every `.swiftinfer/` artifact is read and written
/// with. Deliberately non-generic: the settings do not depend on the artifact,
/// so all five share one instance rather than one per specialisation — and
/// Swift forbids static stored properties in a generic type regardless.
enum CanonicalJSON {
    static let encoder: JSONEncoder = {
        let configured = JSONEncoder()
        configured.outputFormatting = [.prettyPrinted, .sortedKeys]
        configured.dateEncodingStrategy = .iso8601
        return configured
    }()

    static let decoder: JSONDecoder = {
        let configured = JSONDecoder()
        configured.dateDecodingStrategy = .iso8601
        return configured
    }()
}

/// The one load/write implementation the five `.swiftinfer/` artifacts share.
///
/// **Read flattens, write throws**, and the asymmetry is deliberate: a missing
/// or corrupt artifact yields `(.empty, [warnings])` because a first run has no
/// file and a stale one should not stop the tool, while writing happens only on
/// an explicit gesture like `discover --update-baseline`, where a silent
/// failure would be worse than a thrown error.
///
/// **Missing and malformed are different**, and so is explicit versus implicit.
/// An explicit `--baseline <path>` that does not exist *warns* — the user named
/// a file and deserves to hear it is not there. The implicit lookup missing is
/// *silent*, because that is simply the state before the first write. Malformed
/// warns either way.
///
/// **A file that can't be read is never written over** by a command that adds to it: see `update`. An
/// artifact read as `.empty` after a failure looks like one with nothing in it, and writing that back
/// loses everything in the file.
public enum JSONArtifactStore<Artifact: JSONArtifact> {
    public struct Result: Equatable {
        public let artifact: Artifact
        public let warnings: [String]
        public let packageRoot: URL?

        public init(artifact: Artifact, warnings: [String], packageRoot: URL?) {
            self.artifact = artifact
            self.warnings = warnings
            self.packageRoot = packageRoot
        }
    }

    /// The artifact's path relative to the package root, from `Artifact.conventionalRelativePath`.
    public static var conventionalRelativePath: String { Artifact.conventionalRelativePath }

    /// Loads the artifact from `explicitPath` or the package root above `directory`, never throwing.
    public static func load(
        startingFrom directory: URL,
        explicitPath: URL? = nil,
        fileSystem: FileSystemReader = DefaultFileSystemReader()
    ) -> Result {
        let packageRoot = DirectoryAncestors.packageRoot(above: directory, fileSystem: fileSystem)
        if let explicitPath {
            return loadExplicit(path: explicitPath, packageRoot: packageRoot, fileSystem: fileSystem)
        }
        return loadImplicit(directory: directory, packageRoot: packageRoot, fileSystem: fileSystem)
    }

    /// Write `artifact` to `path` atomically, creating the `.swiftinfer/` chain
    /// if needed. `sortedKeys` + `prettyPrinted` so the file diffs cleanly
    /// across runs — the M6 plan's "byte-stable across re-saves" bar.
    public static func write(_ artifact: Artifact, to path: URL) throws {
        let data = try CanonicalJSON.encoder.encode(artifact)
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: path, options: .atomic)
    }

    /// Writes what `change` makes of the artifact at `path`, or of an empty one if there is no file.
    ///
    /// The file is read again just before it is written, so what is replaced is what was read. Throws
    /// `UnreadableFileError`, and leaves the file alone, if it can't be read.
    public static func update(at path: URL, _ change: (Artifact) -> Artifact) throws {
        try write(change(readable(at: path)), to: path)
    }

    /// The artifact at `path`, or an empty one if there is no file. Throws `UnreadableFileError` if there
    /// is one that can't be read.
    @discardableResult
    static func readable(at path: URL) throws -> Artifact {
        let fileSystem = DefaultFileSystemReader()
        guard fileSystem.fileExists(atPath: path.path) else { return .empty }
        return try read(at: path, fileSystem: fileSystem)
    }

    /// The artifact's conventional path under `packageRoot`.
    public static func defaultPath(for packageRoot: URL) -> URL {
        packageRoot.appendingPathComponent(Artifact.conventionalRelativePath)
    }

    // MARK: - Explicit + implicit paths

    private static func loadExplicit(
        path: URL,
        packageRoot: URL?,
        fileSystem: FileSystemReader
    ) -> Result {
        guard fileSystem.fileExists(atPath: path.path) else {
            return Result(
                artifact: .empty,
                warnings: ["\(Artifact.artifactNoun) file not found at \(path.path)"],
                packageRoot: packageRoot
            )
        }
        return parse(at: path, packageRoot: packageRoot, fileSystem: fileSystem)
    }

    private static func loadImplicit(
        directory: URL,
        packageRoot: URL?,
        fileSystem: FileSystemReader
    ) -> Result {
        // Without a `Package.swift`, as in an Xcode project, the file is beside the sources: that is where
        // the writers put it.
        let path = defaultPath(for: packageRoot ?? directory)
        guard fileSystem.fileExists(atPath: path.path) else {
            return Result(artifact: .empty, warnings: [], packageRoot: packageRoot)
        }
        return parse(at: path, packageRoot: packageRoot, fileSystem: fileSystem)
    }

    private static func parse(
        at path: URL,
        packageRoot: URL?,
        fileSystem: FileSystemReader
    ) -> Result {
        do {
            let artifact = try read(at: path, fileSystem: fileSystem)
            var warnings: [String] = []
            // A newer file is read, not rejected: the fields this build knows
            // still decode, and refusing the whole artifact would lose them.
            if artifact.schemaVersion > Artifact.currentSchemaVersion {
                warnings.append(
                    "\(Artifact.artifactNoun) at \(path.path): file schemaVersion "
                        + "\(artifact.schemaVersion) is newer than "
                        + "v\(Artifact.currentSchemaVersion); loading what we can"
                )
            }
            warnings += artifact.unreadRecords.map { record in
                "\(Artifact.artifactNoun) at \(path.path): the record of \(record.identityHash ?? "no identity") "
                    + "is passed over, and kept in the file, as it can't be read (\(record.reason))"
            }
            return Result(artifact: artifact, warnings: warnings, packageRoot: packageRoot)
        } catch {
            return Result(artifact: .empty, warnings: [error.problem], packageRoot: packageRoot)
        }
    }

    private static func read(
        at path: URL,
        fileSystem: FileSystemReader
    ) throws(UnreadableFileError) -> Artifact {
        do {
            return try CanonicalJSON.decoder.decode(Artifact.self, from: fileSystem.contents(of: path))
        } catch let error as DecodingError {
            // `DecodingError` is separated from the general case because its
            // description names the offending key and type, which is the whole
            // diagnosis; `localizedDescription` on it says only "data corrupted".
            throw UnreadableFileError(
                problem: "could not parse \(Artifact.artifactNoun) at \(path.path): \(error)"
            )
        } catch {
            throw UnreadableFileError(
                problem: "could not read \(Artifact.artifactNoun) at \(path.path): "
                    + error.localizedDescription
            )
        }
    }
}

public extension JSONArtifact {
    /// Most artifacts are read whole, or not at all.
    var unreadRecords: [UnreadRecord] { [] }

    /// What the unread records are about. Somebody decided on these too, so a triage doesn't ask about
    /// them: the answer would take the record's place.
    internal var unreadIdentities: Set<String> { Set(unreadRecords.compactMap(\.identityHash)) }
}

extension Baseline: JSONArtifact {
    public static var artifactNoun: String { "baseline" }
    public static var conventionalRelativePath: String { ".swiftinfer/baseline.json" }
}

extension Decisions: JSONArtifact {
    public static var artifactNoun: String { "decisions" }
    public static var conventionalRelativePath: String { ".swiftinfer/decisions.json" }
}

extension VerifyEvidenceLog: JSONArtifact {
    public static var artifactNoun: String { "verify-evidence" }
    public static var conventionalRelativePath: String { ".swiftinfer/verify-evidence.json" }
}

extension InteractionBaseline: JSONArtifact {
    public static var artifactNoun: String { "interaction-baseline" }
    public static var conventionalRelativePath: String { ".swiftinfer/interaction-baseline.json" }
}

extension InteractionDecisions: JSONArtifact {
    public static var artifactNoun: String { "interaction-decisions" }
    public static var conventionalRelativePath: String { ".swiftinfer/interaction-decisions.json" }
}

extension PostAcceptanceOutcomeLog: JSONArtifact {
    public static var artifactNoun: String { "post-acceptance-outcomes" }
    public static var conventionalRelativePath: String { PostAcceptanceOutcomesStore.conventionalRelativePath }
}

extension InteractionPostAcceptanceOutcomeLog: JSONArtifact {
    public static var artifactNoun: String { "interaction-post-acceptance-outcomes" }
    public static var conventionalRelativePath: String {
        InteractionPostAcceptanceOutcomesStore.conventionalRelativePath
    }
}

extension VerifyCorpus: JSONArtifact {
    public static var artifactNoun: String { "verify-corpus" }
    public static var conventionalRelativePath: String { VerifyCorpusStore.conventionalRelativePath }
}
