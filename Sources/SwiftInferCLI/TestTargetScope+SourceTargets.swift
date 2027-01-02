import Foundation

extension TestTargetScope {

    /// Where one non-test target's code is, as the manifest declares it.
    struct SourceTarget {
        let name: String
        let directory: URL
        /// The targets it depends on, directly or not. `nil` when that isn't known.
        let dependencies: Set<String>?
        /// What the target builds and leaves out, as paths in `directory`. No `sources` means all of it.
        var sources: [String]?
        var exclude: [String] = []
        /// Directories below this one that belong to other targets.
        var nested: [URL] = []

        /// Whether the target's code can call the code of the target called `name`.
        func reaches(_ name: String) -> Bool { dependencies?.contains(name) ?? true }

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

    /// The directories of the package's own targets that one of `origins` depends on, directly or not. A test
    /// target can depend on another one.
    static func sourceTargets(reachedFrom origins: [String], packageRoot: URL) -> [URL] {
        guard let dumped = dump(packageRoot: packageRoot) else { return [] }
        let byName = Dictionary(dumped.targets.map { ($0.name, $0) }) { first, _ in first }
        let sources = (sourceTargets(packageRoot: packageRoot) ?? []).map { ($0.name, $0.directory) }
        let tests = dumped.targets.filter(\.isTest).map { ($0.name, directory(of: $0, packageRoot: packageRoot)) }
        return (sources + tests)
            .filter { target, _ in origins.contains { $0 != target && reaches(target, from: $0, in: byName) } }
            .map(\.1)
    }

    /// Every target with code of the package's own whose directory exists, except tests and plugins,
    /// which nothing can call. `nil` when the manifest can't be read.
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
        let byName = Dictionary(dumped.targets.map { ($0.name, $0) }) { first, _ in first }
        return placed.filter { !["test", "plugin", "binary", "system"].contains($0.0.type) }.map { target, directory in
            SourceTarget(
                name: target.name, directory: directory,
                dependencies: Set(byName.keys.filter { reaches($0, from: target.name, in: byName) }),
                sources: target.sources, exclude: target.exclude ?? [],
                nested: placed.map(\.1).filter { $0.path.hasPrefix(directory.path + "/") }
            )
        }
    }
}
