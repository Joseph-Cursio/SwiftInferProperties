import Foundation
import SwiftInferCore

/// Pages an earlier run wrote that this one wouldn't.
extension DoccPageBuilder {

    /// The author is told to delete these, so each must be one this index can answer for: `docc`
    /// wrote it, today's `pages` don't replace it, and every law on it is one `log` has a record
    /// for. Such a law was refuted, withheld, or published on another page. A page with any other
    /// law on it may belong to another package that shares the folder, or be right for all this
    /// run can tell, as every page is when the evidence can't be read.
    ///
    /// Laws are matched by their text. So a page worded for an older index can be missed, and
    /// another package's page can be named when it says exactly what this index would.
    static func stalePages(
        index: IndexStore.Index,
        log: VerifyEvidenceLog,
        pages: [DoccPage],
        outputDir: URL
    ) -> [URL] {
        // Lowercased, because on most Macs `Texttools.md` is `TextTools.md`.
        let current = Set(pages.map { $0.fileName.lowercased() })
        return measuredBullets(index: index, log: log)
            .filter { !current.contains($0.key.lowercased()) }
            .map { (outputDir.appendingPathComponent($0.key), $0.value) }
            .filter { file, measured in
                guard let text = try? String(contentsOf: file, encoding: .utf8),
                      text.contains(provenanceMarker) else { return false }
                let bullets = text.split(separator: "\n").filter { $0.hasPrefix("- **") }.map(String.init)
                return !bullets.isEmpty && measured.isSuperset(of: bullets)
            }
            .map(\.0)
            .sorted { $0.path < $1.path }
    }

    /// By file name, the line for each law in `index` that `log` has a record for. View models'
    /// invariants once went where a top-level function's do, so those are listed there as well.
    private static func measuredBullets(
        index: IndexStore.Index, log: VerifyEvidenceLog
    ) -> [String: Set<String>] {
        let measured = Set(log.records.map { normalizeHash($0.identityHash) })
        var bullets: [String: Set<String>] = [:]
        for entry in index.entries where measured.contains(normalizeHash(entry.identityHash)) {
            let property = algebraicProperty(entry)
            bullets[fileName(for: property.container), default: []].insert(bullet(property))
        }
        for entry in index.interactionEntries where measured.contains(normalizeHash(entry.identityHash)) {
            let property = interactionProperty(entry)
            for container in [property.container, enclosingName(entry.reducerQualifiedName)] {
                bullets[fileName(for: container), default: []].insert(bullet(property))
            }
        }
        return bullets
    }
}
