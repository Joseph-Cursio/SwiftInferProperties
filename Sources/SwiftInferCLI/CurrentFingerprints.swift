import Foundation
import SwiftInferCore

/// What each indexed law's subject looks like in the source right now, for a reader of the index
/// that must not repeat a verdict about code that has changed.
///
/// The index can't answer this. Its fingerprints are as old as the last `swift-infer index`, and it
/// keeps rows for laws no later scan found, so a deleted function would still look unchanged.
enum CurrentFingerprints {

    /// Keyed by normalized identity. A law missing from the result can't be matched to any code.
    static func of(
        _ index: IndexStore.Index,
        checking identities: Set<String>,
        packageRoot: URL,
        diagnostics: any DiagnosticOutput
    ) throws -> [String: String] {
        var result: [String: String] = [:]
        for entry in index.interactionEntries {
            let identity = VerifyEvidenceRecorder.normalizedIdentityHash(entry.identityHash)
            guard identities.contains(identity) else { continue }
            result[identity] = InteractionSubjectFingerprint.of(location: entry.location)
        }
        let algebraic = index.entries.filter {
            identities.contains(VerifyEvidenceRecorder.normalizedIdentityHash($0.identityHash))
        }
        for root in scanRoots(for: algebraic, packageRoot: packageRoot) {
            // The scan and the rule `discover` checks its own evidence with. Nothing is written.
            let pipeline = try SwiftInferCommand.Discover.collectVisibleSuggestions(
                directory: root, diagnostics: diagnostics, includePossible: SettingOverride(true)
            )
            let found = SwiftInferCommand.Discover.fingerprintsByIdentity(
                for: pipeline.suggestions, summaries: pipeline.summaries
            )
            result.merge(found) { first, _ in first }
        }
        return result
    }

    /// `Sources`, plus the top-level directory of any entry a manifest's `path:` puts elsewhere.
    static func scanRoots(for entries: [SemanticIndexEntry], packageRoot: URL) -> [URL] {
        guard !entries.isEmpty else { return [] }
        let prefix = packageRoot.path + "/"
        let elsewhere = entries.compactMap { entry -> String? in
            guard entry.location.hasPrefix(prefix) else { return nil }
            let parts = entry.location.dropFirst(prefix.count).split(separator: "/")
            return parts.count > 1 ? String(parts[0]) : nil
        }
        return Set(elsewhere + ["Sources"]).sorted()
            .map { packageRoot.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}
