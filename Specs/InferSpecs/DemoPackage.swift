import Foundation

/// A package on disk with one source file and one test file, for the parts of the tool that read a directory. Each
/// scenario that needs one gets its own, in the temporary directory, and it is deleted with the scenario.
final class DemoPackage {
    /// Where the one source file and the one test file are, from the root.
    static let sourcePath = "Sources/Demo/Demo.swift"
    static let testPath = "Tests/DemoTests/DemoTests.swift"

    let root: URL

    /// The target the source file is in: what `--target Demo` would name.
    var sources: URL { root.appendingPathComponent("Sources/Demo") }

    /// The test target.
    var tests: URL { root.appendingPathComponent("Tests/DemoTests") }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("InferSpecs-\(UUID().uuidString)")
        for directory in [sources, tests] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try write(Self.manifest, to: "Package.swift")
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// The manifest, unless a scenario gives one of its own: a library, which `verify` can import, and its tests.
    private static let manifest = """
        // swift-tools-version: 6.1
        import PackageDescription

        let package = Package(
            name: "Demo",
            platforms: [.macOS(.v14)],
            products: [.library(name: "Demo", targets: ["Demo"])],
            targets: [
                .target(name: "Demo"),
                .testTarget(name: "DemoTests", dependencies: ["Demo"]),
            ]
        )

        """

    /// Writes a file of any kind, by its path from the package's root, over any there is.
    func write(_ text: String, to path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: file)
    }

    /// Every file in the package, by its path from the root, but for what a build makes.
    func files() throws -> [String: Data] {
        var files: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path)
        where !path.split(separator: "/").contains(".build") {
            let file = root.appendingPathComponent(path)
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue {
                files[path] = try Data(contentsOf: file)
            }
        }
        return files
    }

    /// `text` with the package's own path left out, so that a feature can show the paths a command prints. On macOS
    /// the temporary directory is a link to one under /private, and a command may print either.
    func withoutRoot(_ text: String) -> String {
        ["/private\(root.path)/", "\(root.path)/"].reduce(text) { shortened, prefix in
            shortened.replacingOccurrences(of: prefix, with: "")
        }
    }

    /// Writes the one source file, over the last one.
    func writeSource(_ text: String) throws {
        try write(text, to: Self.sourcePath)
    }

    /// Writes the one test file, over the last one.
    func writeTests(_ text: String) throws {
        try write(text, to: Self.testPath)
    }
}
