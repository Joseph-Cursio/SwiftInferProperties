import Foundation
import SwiftInferCore

extension CurrentFingerprints {

    /// The directories to scan for a package's laws, and which of the files in them it builds.
    ///
    /// Only `Sources` for most packages. A target kept elsewhere can call into one the index never
    /// names, and shares no directory with it but the package's own, which also holds tests,
    /// examples and checkouts. So then the manifest says where the code is.
    struct SourceLayout {
        let roots: [URL]
        private let packageRoot: URL
        /// `nil` when everything scanned counts, as it does when that is only `Sources`.
        private let isBuilt: ((String) -> Bool)?

        init(for locations: [String], packageRoot: URL) {
            self.packageRoot = packageRoot
            let sources = packageRoot.appendingPathComponent("Sources")
            let named = Set(locations.map { CurrentFingerprints.scanRoot(for: $0, packageRoot: packageRoot) })
            let hasSources = FileManager.default.fileExists(atPath: sources.path)
            if hasSources, named.allSatisfy({ $0 == sources || $0.path.hasPrefix(sources.path + "/") }) {
                roots = named.union([sources]).sorted { $0.path < $1.path }
                isBuilt = nil
                return
            }
            let targets = TestTargetScope.sourceTargets(packageRoot: packageRoot) ?? []
            var directories = named.union(hasSources ? [sources] : [])
            if targets.isEmpty {
                // No manifest to go by, so nothing outside the directories the index names.
                isBuilt = { file in
                    named.contains(CurrentFingerprints.scanRoot(for: file + ":1", packageRoot: packageRoot))
                }
            } else {
                directories.formUnion(targets.map { target in
                    let inside = target.directory.appendingPathComponent("any.swift").path + ":1"
                    return target.directory.path == packageRoot.path ? packageRoot
                        : CurrentFingerprints.scanRoot(for: inside, packageRoot: packageRoot)
                })
                isBuilt = { file in targets.contains { $0.builds(file) } }
            }
            if directories.contains(packageRoot) {
                directories = directories.filter { $0 == packageRoot || CurrentFingerprints.isSymbolicLink($0) }
            }
            roots = directories.filter { FileManager.default.fileExists(atPath: $0.path) }.sorted { $0.path < $1.path }
        }

        /// Whether the package builds `file`, a path with its symlinks resolved.
        func builds(_ file: String) -> Bool {
            guard let isBuilt else { return true }
            return isBuilt(file) && !isInNestedPackage(file)
        }

        private func isInNestedPackage(_ file: String) -> Bool {
            let root = packageRoot.resolvingSymlinksInPath().path
            guard file.hasPrefix(root + "/") else { return false }
            var directory = URL(fileURLWithPath: file).deletingLastPathComponent()
            while directory.path.count > root.count {
                if ConstructionUniverse.holdsManifest(directory) { return true }
                directory.deleteLastPathComponent()
            }
            return false
        }
    }
}
