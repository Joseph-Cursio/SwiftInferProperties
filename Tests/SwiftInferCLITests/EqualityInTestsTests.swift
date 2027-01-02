import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

@Suite("The `==` that an accepted test can use is looked for where the test is written")
struct EqualityInTestsTests {

    /// The names found when each of `folders` has a file that makes a type of the same name `Equatable`.
    private static func names(
        in folders: [String], manifest: String?, writtenTo generated: String, reading testDirectories: [String] = []
    ) throws -> Set<String> {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("equality-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in folders {
            let directory = root.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = folder.replacingOccurrences(of: "/", with: "")
            try "extension \(name): Equatable {}".write(
                to: directory.appendingPathComponent("File.swift"), atomically: true, encoding: .utf8
            )
        }
        if let manifest {
            let text = "// swift-tools-version:6.1\nimport PackageDescription\n"
                + "let package = Package(name: \"P\", targets: [\(manifest)])"
            try text.write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        }
        return EqualityInTests(
            packageRoot: root, generatedRoot: root.appendingPathComponent(generated),
            scannedDirectory: root.appendingPathComponent("Sources/Demo"),
            testDirectories: testDirectories.map(root.appendingPathComponent), typeNames: ScannedTypeNames()
        ).names
    }

    @Test("in the test target and in what it depends on, tests too, and not in other targets")
    func package() throws {
        let names = try Self.names(
            in: ["Sources/Demo", "Sources/Support", "Tests/Shared", "Tests/DemoTests", "Tests/OtherTests"],
            manifest: """
                .target(name: "Demo"), .target(name: "Support"),
                .testTarget(name: "Shared", dependencies: ["Demo", "Support"]),
                .testTarget(name: "DemoTests", dependencies: ["Shared"]),
                .testTarget(name: "OtherTests", dependencies: ["Demo"])
                """,
            writtenTo: "Tests/DemoTests/Generated", reading: ["Tests/OtherTests"]
        )
        #expect(names == ["SourcesSupport", "TestsShared", "TestsDemoTests"])
    }

    @Test("without a manifest, in the test directories and around the folder that is written to", arguments: [
        ("AppTests/Generated", ["AppTests", "Others"]), ("AppTests", ["AppTests", "Others"]),
        ("Generated", ["Others"]),
    ] as [(String, Set<String>)])
    func project(generated: String, expected: Set<String>) throws {
        let names = try Self.names(
            in: ["App", "AppTests", "Others"], manifest: nil, writtenTo: generated, reading: ["Others"]
        )
        #expect(names == expected)
    }
}
