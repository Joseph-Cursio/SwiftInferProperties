import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// What `discover` and `scaffold` write for types that contain themselves, compiled in a package and
/// run. `RecursiveHelpersInFilesTests` reads the text of the same files.
@Suite(.tags(.subprocess))
struct RecursiveWrittenFilesMeasuredTests {

    private struct AcceptAll: PromptInput {
        func readLine() -> String? { "A" }
    }

    private final class Recorder: DiscoverOutput, @unchecked Sendable {
        private(set) var text = ""

        func write(_ text: String) { self.text += text + "\n" }
    }

    private struct SilentDiagnostics: DiagnosticOutput {
        func writeDiagnostic(_: String) { /* no-op */ }
    }

    private static let source = """
        public struct Node: Equatable, Sendable { let size: Int; let kids: [Node] }
        public struct Person: Equatable { let age: Int; let teams: [Team] }
        public struct Team: Equatable { let size: Int; let members: [Person] }
        public struct House: Equatable { let owner: Person }
        public final class Handle: Sendable {}
        public struct Holder { let root: Node; let handle: Handle }
        public struct Club { let owner: Person; let handle: Handle }

        /// Returns the node with its kids in order of size.
        public func normalize(_ node: Node) -> Node {
            Node(size: node.size, kids: node.kids.sorted { $0.size < $1.size })
        }

        /// Returns the node itself.
        public func canonicalize(_ node: Node) -> Node { node }

        /// Returns the house itself.
        public func sanitize(_ house: House) -> House { house }

        /// Whether two nodes have the same size.
        public func areEquivalent(_ lhs: Node, _ rhs: Node) -> Bool { lhs.size == rhs.size }

        public struct Outer {
            public struct Item: Equatable, Codable { let size: Int }

            /// Returns the item itself.
            public static func normalized(_ item: Item) -> Item { item }
        }

        public struct Shop {
            public struct Coin: Equatable, Sendable { let cents: Int; var isOK: Bool { true } }
            public static let identity: Coin = Coin(cents: 0)
            public static func combine(_ lhs: Coin, _ rhs: Coin) -> Coin { Coin(cents: lhs.cents &+ rhs.cents) }
            public static func stir(_ lhs: Coin, with rhs: Coin) -> Coin { Coin(cents: max(lhs.cents, rhs.cents)) }
            \(mark) public static func polish(_ coin: Coin) -> Coin { coin }
        }
        public func wind(_ coin: Shop.Coin) -> Shop.Coin { Shop.Coin(cents: coin.cents &+ 1) }
        public func unwind(_ coin: Shop.Coin) -> Shop.Coin { Shop.Coin(cents: coin.cents &- 1) }
        """

    /// The package that is built doesn't have the macro, so this is taken out again.
    private static let mark = #"@CheckProperty(.preservesInvariant(\Coin.isOK))"#

    /// Not every law that was written holds: `wind` isn't idempotent.
    private static let filter = "[./]((normalize|normalized|canonicalize|areEquivalent)_"
        + "|combine_hasIdentity|stir_isCommutative|polish_preservesInvariant|wind_unwind)"

    private static let handWritten = """
        import Testing
        @testable import Trees

        struct HandWritten {
            @Test func stirring() {
                let one = Shop.Coin(cents: 1); let two = Shop.Coin(cents: 2)
                #expect(Shop.stir(one, with: two) == Shop.stir(two, with: one))
            }
        }
        """

    /// Two test targets hold the same files. In the second everything is on the main actor unless it
    /// says otherwise, and a generator isn't.
    private static let manifest = """
        // swift-tools-version: 6.2
        import PackageDescription
        let kit: [Target.Dependency] = [
            "Trees",
            .product(name: "PropertyLawKit", package: "SwiftPropertyLaws"),
            .product(name: "PropertyBased", package: "swift-property-based"),
        ]
        let package = Package(
            name: "Trees", platforms: [.macOS(.v14)],
            dependencies: [
                \(VerifierWorkdir.swiftPropertyLawsDependencyLine),
                \(VerifierWorkdir.swiftPropertyBasedDependencyLine),
            ],
            targets: [
                .target(name: "Trees"),
                .testTarget(name: "TreesTests", dependencies: kit),
                .testTarget(
                    name: "MainActorTests", dependencies: kit, swiftSettings: [.defaultIsolation(MainActor.self)]
                ),
            ]
        )
        """

    /// The accepted tests share a target, so three of them declare functions for `Node`. That of `House`
    /// is compiled and not run: through SwiftPropertyLaws 4.16.0 one `Person` can hold a million others.
    /// It names `House` only, and the types inside are public and don't say that they are `Sendable`.
    /// `Outer.Item` and `Shop.Coin` are there for their names: the signatures say `Item` and `Coin`, which no
    /// test file knows. `Shop` has a law with a constant, one with a key path and one from a test, and `wind`
    /// has an inverse.
    @Test("accepted tests, a filled-in scaffold and a filled-in oracle build together, and the tests pass")
    func writtenFilesBuildAndRun() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("recursive-files/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("Sources/Trees")
        let tests = root.appendingPathComponent("Tests/TreesTests")
        for directory in [sources, tests] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try write(Self.manifest, to: root.appendingPathComponent("Package.swift"))
        try write(Self.source, to: sources.appendingPathComponent("Trees.swift"))
        try write(Self.handWritten, to: tests.appendingPathComponent("HandWritten.swift"))

        // Before accepting: an accepted suggestion is not shown again.
        let oracle = try Self.filledInOracle(from: sources)
        try SwiftInferCommand.Discover.run(
            directory: sources, output: Recorder(), includePossible: true, explicitOutputDirectory: tests,
            interactive: true, promptInput: AcceptAll(), diagnostics: SilentDiagnostics()
        )
        let written = try FileManager.default.subpathsOfDirectory(atPath: tests.path).filter { $0.hasSuffix(".swift") }
        #expect(written.count == 18, "16 tests, the shims and the test written by hand; found \(written)")
        let unmarked = Self.source.replacingOccurrences(of: Self.mark, with: "")
        try write(unmarked, to: sources.appendingPathComponent("Trees.swift"))

        let scaffold = try SwiftInferCommand.Scaffold.scaffold(directory: sources, diagnostics: SilentDiagnostics())
        let stubs = try #require(scaffold.fileText)
            .replacingOccurrences(of: "<#Generator<Handle>#>", with: "Gen<Handle>.always(Handle())")
        try write("@testable import Trees\n" + stubs, to: tests.appendingPathComponent("Scaffolds.swift"))
        try FileManager.default.copyItem(at: tests, to: root.appendingPathComponent("Tests/MainActorTests"))
        // Only here: the oracle's own reference function is on the main actor in the other target.
        try write(oracle, to: tests.appendingPathComponent("Oracle.swift"))

        let output = try Self.swiftTest(in: root, filter: Self.filter)
        let errors = output.split(separator: "\n").filter { $0.contains(".swift:") && $0.contains("error:") }
        try #require(errors.isEmpty, "the written files did not compile:\n\(errors.joined(separator: "\n"))")
        for (name, targets) in [
            ("normalize_isIdempotent", 2), ("canonicalize_isIdempotent", 2), ("normalized_isIdempotent", 2),
            ("areEquivalent_isAnEquivalence", 2), ("canonicalize_matchesReferenceDefinition", 1),
            ("combine_hasIdentity_identity", 2), ("stir_isCommutative", 2),
            ("polish_preservesInvariant_Shop_Coin_isOK", 2), ("wind_unwind_inversePair", 2),
        ] {
            let passes = output.components(separatedBy: "Test \(name)() passed").count - 1
            #expect(passes == targets, "\(name) should pass in \(targets) target(s); got:\n\(output.suffix(4_000))")
        }
    }

    private func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The oracle printed for `canonicalize`, with its reference written out.
    private static func filledInOracle(from sources: URL) throws -> String {
        let recorder = Recorder()
        try SwiftInferCommand.Discover.run(
            directory: sources, output: recorder, docstringAdvice: true, diagnostics: SilentDiagnostics()
        )
        let entries = recorder.text.components(separatedBy: "\n  • ")
        let entry = try #require(entries.first { $0.hasPrefix("canonicalize(_:)") }, "got:\n\(recorder.text)")
        let marker = try #require(entry.range(of: "then run it) ──\n"))
        let code = entry[marker.upperBound...].split(separator: "\n", omittingEmptySubsequences: false)
            .prefix { $0.isEmpty || $0.hasPrefix("    ") }
            .map { String($0.dropFirst(4)).contains("fatalError(") ? "    node" : String($0.dropFirst(4)) }
        return """
            import PropertyBased
            import PropertyLawKit
            import Testing
            @testable import Trees

            \(code.joined(separator: "\n"))
            """
    }

    private static func swiftTest(in root: URL, filter: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift", "test", "--package-path", root.path, "--filter", filter]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
