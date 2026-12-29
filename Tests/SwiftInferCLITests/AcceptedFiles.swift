import Foundation
@testable import SwiftInferCLI

/// The test files that `discover --interactive` writes for some sources when every suggestion is accepted.
struct AcceptedFiles {

    private struct AcceptAll: PromptInput {
        func readLine() -> String? { "A" }
    }

    let files: [String]
    let text: String
    let notes: String

    /// - Parameters:
    ///   - other: a module beside `Demo`, by name and source.
    ///   - handWritten: the test cases of the package, which can state laws of their own.
    static func accept(
        _ sources: String..., other: (name: String, source: String)? = nil, handWritten: String? = nil
    ) throws -> Self {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nested-gate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Sources/Demo")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (index, source) in sources.enumerated() {
            let file = directory.appendingPathComponent("File\(index).swift")
            try source.write(to: file, atomically: true, encoding: .utf8)
        }
        if let other {
            let module = root.appendingPathComponent("Sources/\(other.name)")
            try FileManager.default.createDirectory(at: module, withIntermediateDirectories: true)
            let file = module.appendingPathComponent("Other.swift")
            try other.source.write(to: file, atomically: true, encoding: .utf8)
        }
        // Imports are worked out, and tests read, inside a package only. Without one this is much faster.
        if other != nil || handWritten != nil {
            let manifest = root.appendingPathComponent("Package.swift")
            try "// swift-tools-version:6.1".write(to: manifest, atomically: true, encoding: .utf8)
        }
        let tests = root.appendingPathComponent("Tests/DemoTests")
        if let handWritten {
            try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
            let suite = "import Testing\n@testable import Demo\nstruct Hand {\n\(handWritten)\n}"
            try suite.write(to: tests.appendingPathComponent("Hand.swift"), atomically: true, encoding: .utf8)
        }
        let diagnostics = DPRecordingDiagnosticOutput()
        try SwiftInferCommand.Discover.run(
            directory: directory.deletingLastPathComponent(), output: DPRecordingOutput(), includePossible: true,
            explicitOutputDirectory: tests, interactive: true, promptInput: AcceptAll(), diagnostics: diagnostics
        )
        let names = ((try? FileManager.default.subpathsOfDirectory(atPath: tests.path)) ?? [])
            .filter { $0.hasSuffix("Tests.swift") }
        return Self(
            files: names.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted(),
            text: try names.map { try String(contentsOf: tests.appendingPathComponent($0), encoding: .utf8) }.joined(),
            notes: diagnostics.joined
        )
    }
}
