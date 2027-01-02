import Foundation
import SwiftInferCore

/// V2.0 — disk-resident decisions lookup for the interaction-invariant
/// accept-flow: `accept-interaction --decisions <path>` and
/// `accept-check-interaction --decisions <path>`. Resolves
/// `.swiftinfer/interaction-decisions.json`.
///
/// The load/write behaviour lives in ``JSONArtifactStore``, shared with the
/// four sibling artifacts; what stays here is the name `Result.decisions`,
/// which callers read.
public enum InteractionDecisionsLoader {

    public struct Result: Equatable {
        public let decisions: InteractionDecisions
        public let warnings: [String]
        public let packageRoot: URL?

        public init(decisions: InteractionDecisions, warnings: [String], packageRoot: URL?) {
            self.decisions = decisions
            self.warnings = warnings
            self.packageRoot = packageRoot
        }
    }

    /// The interaction decisions file's path relative to the package root.
    public static let conventionalRelativePath = InteractionDecisions.conventionalRelativePath

    /// Loads interaction decisions from `explicitPath` or the package root above `directory`.
    public static func load(
        startingFrom directory: URL,
        explicitPath: URL? = nil
    ) -> Result {
        let result = Store.load(
            startingFrom: directory,
            explicitPath: explicitPath
        )
        return Result(
            decisions: result.artifact,
            warnings: result.warnings,
            packageRoot: result.packageRoot
        )
    }

    /// Writes `decisions` to `path` as canonical JSON, creating `.swiftinfer/` if needed.
    public static func write(_ decisions: InteractionDecisions, to path: URL) throws {
        try Store.write(decisions, to: path)
    }

    /// Adds `records` to the decisions at `path`, each in place of an earlier one on the same suggestion.
    /// Throws, and leaves the file alone, if it can't be read.
    static func record(_ records: [InteractionDecisionRecord], at path: URL) throws {
        try Store.update(at: path) { records.reduce($0) { $0.upserting($1) } }
    }

    /// Throws if there is a file at `path` that can't be read, and `record` would refuse to add to it.
    static func requireReadable(at path: URL) throws {
        try Store.readable(at: path)
    }

    /// The interaction decisions file's path under `packageRoot`.
    public static func defaultPath(for packageRoot: URL) -> URL {
        Store.defaultPath(for: packageRoot)
    }

    private typealias Store = JSONArtifactStore<InteractionDecisions>
}
