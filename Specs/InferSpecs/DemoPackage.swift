import Foundation

/// A package on disk with one source file and one test file, for the parts of the tool that read a directory. Each
/// scenario that needs one gets its own, in the temporary directory, and it is deleted with the scenario.
final class DemoPackage {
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
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// Writes the one source file, over the last one.
    func writeSource(_ text: String) throws {
        try Data(text.utf8).write(to: sources.appendingPathComponent("Demo.swift"))
    }

    /// Writes the one test file, over the last one.
    func writeTests(_ text: String) throws {
        try Data(text.utf8).write(to: tests.appendingPathComponent("DemoTests.swift"))
    }
}
