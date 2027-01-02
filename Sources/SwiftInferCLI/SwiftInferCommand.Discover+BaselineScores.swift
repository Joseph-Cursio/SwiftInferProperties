import Foundation
import SwiftInferCore

extension SwiftInferCommand.Discover {

    /// `suggestions` from a scan of more than one target, such as all of `Sources/`, each with the best score that a
    /// scan of one target gives it, and the Strong ones that only such a scan shows.
    ///
    /// `drift` scans one target. What it finds there can score higher than it did among the other targets, as when
    /// another one has a class of the same name. Or the whole scan left it out, as when the function calls one of
    /// another target that writes to a file. With a baseline of the whole scan, `drift` would warn of these, and a
    /// new baseline wouldn't end that. So the targets are scanned one by one, as `drift` does.
    ///
    /// - Parameter isNarrowed: whether an option such as `--seeds` asked for some suggestions only. None is added then.
    static func withBestOfEachTarget(
        _ suggestions: [Suggestion],
        scanned directory: URL,
        paths: (vocabulary: URL?, config: URL?),
        evidence: DiscoverEvidenceInputs,
        isNarrowed: Bool
    ) throws -> [Suggestion] {
        // One target is scanned too, though it can be all that there is: the tests that are read depend on the
        // folder's name.
        let targets = targetDirectories(under: directory.standardizedFileURL)
        if targets.isEmpty { return suggestions }
        var purity: PackagePurity?
        let found = try targets.flatMap { target in
            // One table for the whole package, unless a target belongs to another one.
            if purity?.covers(target) != true { purity = PackagePurity.forJudging(directory: target) }
            return try collectVisibleSuggestions(
                directory: target, diagnostics: SilentDiagnostics(), explicitVocabularyPath: paths.vocabulary,
                explicitConfigPath: paths.config, evidence: evidence, purity: purity
            ).suggestions
        }
        let best = Dictionary(found.map { ($0.identity, $0.score) }) { $1.tier < $0.tier ? $1 : $0 }
        let scored = suggestions.map { suggestion in
            var updated = suggestion
            if let score = best[suggestion.identity], score.tier < suggestion.score.tier { updated.score = score }
            return updated
        }
        if isNarrowed { return scored }
        var known = Set(suggestions.map(\.identity))
        return scored + found.filter { $0.score.tier <= .strong && known.insert($0.identity).inserted }
    }

    /// The targets inside `directory`, where `drift --target` finds them, tests included: those of the manifest, and
    /// the folders in `Sources/`. Such a folder isn't a target if one of the manifest's is around it or inside it.
    private static func targetDirectories(under directory: URL) -> [URL] {
        let holdsSources = TargetDirectory.isDirectory(directory.appendingPathComponent("Sources"))
        let root = TargetIsolation.packageRoot(containing: directory)
            ?? (holdsSources ? directory : directory.deletingLastPathComponent())
        func resolved(_ names: [String]) -> [URL] {
            names.compactMap { try? TargetDirectory.resolve($0, relativeTo: root).standardizedFileURL }
        }
        let declared = resolved(TargetIsolation.declaredTargetDirectories(packageRoot: root).map(\.name))
        let folders = resolved(TargetDirectory.moduleDirectories(under: root.appendingPathComponent("Sources")))
            .filter { folder in !declared.contains { holds($0, folder) || holds(folder, $0) } }
        return (declared + folders).filter { holds(directory, $0) && !holds($0, directory) }
    }

    /// Whether `inner` is `outer` or in it, as they are written or as the file system has them: `directory` can be a
    /// link to `Sources`, or be written `sources`.
    private static func holds(_ outer: URL, _ inner: URL) -> Bool {
        func onDisk(_ url: URL) -> String { ConstructionUniverse.canonicalPath(url.path) }
        return (inner.path + "/").hasPrefix(outer.path + "/") || (onDisk(inner) + "/").hasPrefix(onDisk(outer) + "/")
    }
}
