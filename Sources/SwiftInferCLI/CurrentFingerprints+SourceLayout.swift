import Foundation
import SwiftInferCore

extension CurrentFingerprints {

    /// Which directories to scan for a package's laws, and which target each file in them belongs to.
    ///
    /// The manifest says. Guessing from folder names doesn't work: a target can be a folder in a
    /// group, or kept outside `Sources`, where tests, examples and checkouts are too.
    struct SourceLayout {
        let roots: [URL]
        private let packageRoot: URL
        let targets: [TestTargetScope.SourceTarget]

        /// `files` are where the index recorded its laws, symlinks resolved.
        init(for files: [String], packageRoot: URL) {
            self.packageRoot = packageRoot
            let declared = TestTargetScope.sourceTargets(packageRoot: packageRoot) ?? []
            targets = declared.isEmpty ? Self.conventionalTargets(packageRoot: packageRoot) : declared
            let isBuilt = { [targets] file in targets.contains { $0.builds(file) } }
            var found = Set(targets.map { Self.root(for: $0.directory, packageRoot: packageRoot) })
            // A law can have been indexed from code no target builds. It is still looked for there.
            for file in files where !isBuilt(file) {
                let directory = URL(fileURLWithPath: file).deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: directory.path) {
                    found.insert(Self.root(for: directory, packageRoot: packageRoot.resolvingSymlinksInPath()))
                }
            }
            let resolvedRoot = packageRoot.resolvingSymlinksInPath().path
            if let whole = found.first(where: { $0.resolvingSymlinksInPath().path == resolvedRoot }) {
                // It holds the others, except what a scan reaches only by starting there.
                found = found.filter { root in
                    let path = root.resolvingSymlinksInPath().path
                    return root == whole || (path != resolvedRoot && !path.hasPrefix(resolvedRoot + "/"))
                        || CurrentFingerprints.isSymbolicLink(root)
                }
            }
            // One spelling of each: the recorded files' are resolved, the targets' may not be.
            roots = Dictionary(found.map { ($0.resolvingSymlinksInPath().path, $0) }) { first, _ in first }
                .values.sorted { $0.path < $1.path }
        }

        /// The target that builds `file`, a path with its symlinks resolved.
        func target(of file: String) -> TestTargetScope.SourceTarget? {
            guard let target = targets.first(where: { $0.builds(file) }) else { return nil }
            let limit = target.directory.resolvingSymlinksInPath().path.count
            var directory = URL(fileURLWithPath: file).deletingLastPathComponent()
            while directory.path.count > limit {
                // A package kept in the target's directory is not part of the target.
                if ConstructionUniverse.holdsManifest(directory) { return nil }
                directory.deleteLastPathComponent()
            }
            return target
        }

        /// The directory to scan for the code in `directory`: `Sources`, or the package's own for a
        /// target kept elsewhere, since a law can be about functions in two targets. A scan follows
        /// a symlink only where it starts, so code behind one is scanned from there.
        private static func root(for directory: URL, packageRoot: URL) -> URL {
            let below = packageRoot.standardizedFileURL.pathComponents
            let path = directory.standardizedFileURL.pathComponents
            guard path.starts(with: below) else { return directory }
            var step = packageRoot
            for name in path.dropFirst(below.count) {
                step.appendPathComponent(name)
                if CurrentFingerprints.isSymbolicLink(step) { return step }
            }
            return path.dropFirst(below.count).first == "Sources"
                ? packageRoot.appendingPathComponent("Sources") : packageRoot
        }

        /// The folders in `Sources`, for a manifest that can't be read.
        private static func conventionalTargets(packageRoot: URL) -> [TestTargetScope.SourceTarget] {
            let sources = packageRoot.appendingPathComponent("Sources")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: sources.path)) ?? []
            return names.sorted().compactMap { name in
                let directory = sources.appendingPathComponent(name).standardizedFileURL
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else { return nil }
                return TestTargetScope.SourceTarget(name: name, directory: directory, dependencies: nil)
            }
        }
    }
}
