import Foundation
import PropertyLawCore
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// What accept does with the functions a test needs for types that contain themselves, besides writing
/// them: each gate, note and extra file that reads the test must read its functions too.
@Suite("Accept reads the functions that make recursive types")
struct RecursiveHelpersAcceptTests {

    private struct Accepted {
        let files: [String: String]
        let notes: String

        var tests: String { files.filter { $0.key != "SwiftInferSendableShims.swift" }.values.joined() }
        var shims: String { files["SwiftInferSendableShims.swift"] ?? "" }
    }

    private struct AcceptAll: PromptInput {
        func readLine() -> String? { "A" }
    }

    /// Accepts all that `discover` suggests for `source`. With `kit`, in a package that resolves that
    /// version, which costs a run of SwiftPM.
    private static func accept(_ source: String, kit: String? = nil) throws -> Accepted {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("accept-rec-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("Sources/Trees")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        if let kit {
            let pin = #"{"identity": "swiftpropertylaws", "state": {"version": "\#(kit)"}}"#
            let resolved = #"{"pins": [\#(pin)], "version": 3}"#
            for (name, text) in [("Package.swift", "// swift-tools-version: 6.1"), ("Package.resolved", resolved)] {
                try text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
        }
        try source.write(to: sources.appendingPathComponent("Trees.swift"), atomically: true, encoding: .utf8)
        let tests = root.appendingPathComponent("Tests/TreesTests")
        let diagnostics = DPRecordingDiagnosticOutput()
        try SwiftInferCommand.Discover.run(
            directory: sources, output: DPRecordingOutput(), explicitOutputDirectory: tests,
            interactive: true, promptInput: AcceptAll(), diagnostics: diagnostics
        )
        let names = (try? FileManager.default.subpathsOfDirectory(atPath: tests.path)) ?? []
        let files = try names.filter { $0.hasSuffix(".swift") }.map { name in
            let url = tests.appendingPathComponent(name)
            return (url.lastPathComponent, try String(contentsOf: url, encoding: .utf8))
        }
        return Accepted(files: Dictionary(uniqueKeysWithValues: files), notes: diagnostics.joined)
    }

    private static let node = "public struct Node: Equatable { let size: Int; let kids: [Node] }\n"

    private static func functions(in text: String) -> Set<String> {
        Set(text.matches(of: /func (__\w+)\(/).map { String($0.output.1) })
    }

    @Test("a type drawn only inside a function is made Sendable too")
    func innerTypeIsShimmed() throws {
        let accepted = try Self.accept(Self.node + """
            public struct Holder: Equatable { let root: Node }
            public func normalize(_ holder: Holder) -> Holder { holder }
            """)
        #expect(Self.functions(in: accepted.tests) == ["__genNode"], "\(accepted)")
        #expect(accepted.shims.contains("extension Holder: @unchecked Sendable {}"))
        #expect(accepted.shims.contains("extension Node: @unchecked Sendable {}"))
    }

    /// `Other`'s function exists by then, because its own test was accepted in the same run.
    @Test("a test gets only the functions it needs")
    func onlyNeededFunctions() throws {
        let accepted = try Self.accept(Self.node + """
            public struct Other: Equatable { let size: Int; let kids: [Other] }
            public func normalize(_ node: Node) -> Node { node }
            public func canonicalize(_ other: Other) -> Other { other }
            """)
        #expect(accepted.files["NormalizeIdempotenceTests.swift"].map(Self.functions) == ["__genNode"])
        #expect(accepted.files["CanonicalizeIdempotenceTests.swift"].map(Self.functions) == ["__genOther"])
    }

    /// With every `Int` as a size, no two nodes relate, and the test reported that it had checked nothing.
    @Test("an equivalence is checked on nodes that relate")
    func equivalenceTies() throws {
        let accepted = try Self.accept(Self.node + """
            public func areEquivalent(_ lhs: Node, _ rhs: Node) -> Bool { lhs.size == rhs.size }
            """)
        #expect(Self.functions(in: accepted.tests) == ["__denseGenNode"], "\(accepted)")
        #expect(accepted.tests.contains("Gen<Int>.int(in: 0...4)"))
        #expect(!accepted.tests.contains("Gen<Int>.int()"))
    }

    @Test("a comparator is checked on both draws")
    func comparatorTies() throws {
        let accepted = try Self.accept(Self.node + """
            public func nodePrecedes(_ lhs: Node, _ rhs: Node) -> Bool { lhs.size < rhs.size }
            """)
        #expect(Self.functions(in: accepted.tests) == ["__genNode", "__denseGenNode"], "\(accepted)")
        #expect(accepted.tests.contains("over: __genNode(4)") && accepted.tests.contains("over: __denseGenNode(4)"))
    }

    @Test("a type on the main actor, built inside the function, withdraws the test")
    func isolatedType() throws {
        let accepted = try Self.accept("""
            @MainActor public struct Panel: Equatable {
                let size: Int; let kids: [Panel]
                init(size: Int, kids: [Panel]) { self.size = size; self.kids = kids }
            }
            public func normalize(_ panel: Panel) -> Panel { panel }
            """)
        #expect(accepted.files.isEmpty, "\(accepted)")
        #expect(accepted.notes.contains("builds a `Panel`"), "\(accepted.notes)")
    }

    @Test("the note on an old kit counts what the function calls")
    func kitFloor() throws {
        let source = """
            public struct Page: Equatable { let link: URL; let kids: [Page] }
            public func normalize(_ page: Page) -> Page { page }
            """
        #expect(try Self.accept(source, kit: "3.3.0").notes.contains("`Gen<URL>.url()`"))
        #expect(!(try Self.accept(source, kit: "4.16.0").notes.contains("`Gen<URL>.url()`")))
    }
}
