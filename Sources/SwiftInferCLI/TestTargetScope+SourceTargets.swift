import Foundation

extension TestTargetScope {

    /// Where one non-test target's code is, as the manifest declares it.
    struct SourceTarget {
        let directory: URL
        /// What the target builds and leaves out, as paths in `directory`. No `sources` means all of it.
        let sources: [String]?
        let exclude: [String]
        /// Directories below this one that belong to other targets.
        var nested: [URL] = []

        /// Whether the target builds `file`, a path with its symlinks resolved.
        func builds(_ file: String) -> Bool {
            func holds(_ path: String) -> Bool {
                let entry = directory.appendingPathComponent(path).resolvingSymlinksInPath().path
                return file == entry || file.hasPrefix(entry + "/")
            }
            guard file.hasPrefix(directory.resolvingSymlinksInPath().path + "/") else { return false }
            return (sources?.contains(where: holds) ?? true)
                && !exclude.contains(where: holds)
                && !nested.contains { file.hasPrefix($0.resolvingSymlinksInPath().path + "/") }
        }
    }

    /// Every non-test target whose directory exists. `nil` when the manifest can't be read.
    static func sourceTargets(packageRoot: URL) -> [SourceTarget]? {
        guard let dumped = dump(packageRoot: packageRoot) else { return nil }
        func directory(of target: DumpedTarget) -> URL? {
            // SwiftPM's own order. A lone target may keep its files directly in `Sources`.
            let parents = target.isTest ? ["Tests", "Sources"] : ["Sources", "Source", "src", "srcs", "Plugins"]
            let conventional = parents.map { "\($0)/\(target.name)" } + (target.isTest ? [] : ["Sources"])
            let named = target.path.flatMap { $0.isEmpty ? nil : [$0] } ?? conventional
            return named
                .map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : packageRoot.appendingPathComponent($0) }
                .map(\.standardizedFileURL)
                .first { FileManager.default.fileExists(atPath: $0.path) }
        }
        let placed = dumped.targets.compactMap { target in directory(of: target).map { (target, $0) } }
        return placed.filter { !$0.0.isTest }.map { target, directory in
            SourceTarget(
                directory: directory, sources: target.sources, exclude: target.exclude ?? [],
                nested: placed.map(\.1).filter { $0.path.hasPrefix(directory.path + "/") }
            )
        }
    }
}
