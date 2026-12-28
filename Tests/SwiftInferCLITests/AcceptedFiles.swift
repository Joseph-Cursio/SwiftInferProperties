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

    /// - Parameter other: a module beside `Demo`, by name and source.
    static func accept(_ sources: String..., other: (name: String, source: String)? = nil) throws -> Self {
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
            // Imports are worked out inside a package only.
            let manifest = root.appendingPathComponent("Package.swift")
            try "// swift-tools-version:6.1".write(to: manifest, atomically: true, encoding: .utf8)
        }
        let tests = root.appendingPathComponent("Tests/DemoTests")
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
