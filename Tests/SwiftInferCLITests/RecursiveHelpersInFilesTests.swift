import Foundation
import PropertyLawCore
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// Every file or snippet that calls `__genNode(4)` declares `__genNode`: an accepted test, a scaffold,
/// and the printed reference oracle. They called it and left it out, so none of them compiled.
///
/// `RecursiveWrittenFilesMeasuredTests` compiles all three, and runs the accepted tests and the oracle.
@Suite("Written files declare the functions that make recursive types")
struct RecursiveHelpersInFilesTests {

    private struct SilentDiagnostics: DiagnosticOutput {
        func writeDiagnostic(_: String) { /* no-op */ }
    }

    private static let types = """
        struct Node: Equatable { let size: Int; let kids: [Node] }
        struct Person: Equatable { let age: Int; let teams: [Team] }
        struct Team: Equatable { let size: Int; let members: [Person] }
        struct Plain: Equatable { let size: Int }
        """

    /// What `text` calls and does not declare. The functions call each other, so this reads them too.
    private static func undeclared(in text: String) -> [String] {
        let declared = Set(text.matches(of: /func (__gen\w+)\(/).map { String($0.output.1) })
        let called = Set(text.matches(of: /(__gen\w+)\(/).map { String($0.output.1) })
        return called.subtracting(declared).sorted()
    }

    private static func declarations(in text: String) -> [String] {
        text.matches(of: /nonisolated private func (__gen\w+)\(/).map { String($0.output.1) }
    }

    // MARK: - Accept

    private static func accepted(_ typeName: String) throws -> String {
        let directory = try makeTriageFixtureDirectory(name: "AcceptRecursive")
        defer { try? FileManager.default.removeItem(at: directory) }
        let corpus = FunctionScanner.scanCorpus(source: types, file: "Types.swift")
        let shapes = TypeShapeBuilder.shapes(from: corpus.typeDecls)
        var context = InteractiveTriage.Context(
            prompt: TriageRecordingPromptInput(scriptedLines: ["A"]),
            output: TriageRecordingOutput(),
            diagnostics: SilentDiagnostics(),
            outputDirectory: directory,
            dryRun: false,
            typeShapesByName: Dictionary(uniqueKeysWithValues: shapes.map { ($0.name, $0) }),
            inheritedTypesByName: ProtocolCoverageMap.inheritedTypesIndex(from: corpus.typeDecls)
        )
        context.testVisibleTypeNames = Set(shapes.map(\.name))
        let result = try InteractiveTriage.run(
            suggestions: [makeIdempotentSuggestion(funcName: "normalize", typeName: typeName)],
            existingDecisions: .empty,
            context: context
        )
        return try String(contentsOf: try #require(result.writtenFiles.first), encoding: .utf8)
    }

    @Test("an accepted test declares what it calls", arguments: ["Node", "[Node]", "Person", "Team"])
    func acceptedTest(typeName: String) throws {
        let file = try Self.accepted(typeName)
        #expect(!Self.declarations(in: file).isEmpty, "got:\n\(file)")
        #expect(Self.undeclared(in: file).isEmpty, "got:\n\(file)")
        #expect(GeneratedFileLayout.parses(file.components(separatedBy: "\n")))
    }

    /// The suite can hold a generator as a `static let`, which can't call one of the suite's methods.
    @Test("the functions stand outside the suite")
    func outsideTheSuite() throws {
        let file = try Self.accepted("Node")
        let helper = try #require(file.range(of: "nonisolated private func __genNode("))
        let suite = try #require(file.range(of: "\nstruct NormalizeIdempotenceTests {"))
        #expect(helper.lowerBound < suite.lowerBound)
        #expect(file.contains("\n}\n\nstruct NormalizeIdempotenceTests {"))
    }

    @Test("a test that calls no such function gets none")
    func plainType() throws {
        #expect(!(try Self.accepted("Plain")).contains("__gen"))
    }

    // MARK: - The isolation gate

    /// The construction is inside the function now, not in the closure that the gate read.
    @Test("a main-actor type built inside the function still withdraws the test")
    func gateReadsTheFunctions() {
        let fact = IsolatedConstructionGate.Fact(
            file: "/pkg/Sources/App/Node.swift", declaredGlobalActor: "MainActor",
            isNonisolated: false, declaresNonisolatedInitializer: false
        )
        func reason(helpers: String) -> String? {
            IsolatedConstructionGate.declineReason(
                stub: "sample: { rng in (__genNode(4)).run(using: &rng) }, property: {}",
                facts: ["Node": fact], helpers: helpers
            ) { _ in nil }
        }
        #expect(reason(helpers: "") == nil)
        #expect(reason(helpers: "Gen<Int>.int().map { Node(size: $0) }")?.contains("builds a `Node`") == true)
    }

    // MARK: - Scaffold

    @Test("a scaffold declares what its stubs call, once each")
    func scaffold() throws {
        let directory = try writeDPFixture(name: "ScaffoldRecursive", contents: Self.types + """

            final class Handle {}
            struct Holder { let root: Node; let handle: Handle }
            struct Drawer { let nodes: [Node]; let handle: Handle }
            struct Club { let owner: Person; let handle: Handle }
            """)
        defer { try? FileManager.default.removeItem(at: directory) }
        let outcome = try SwiftInferCommand.Scaffold.scaffold(directory: directory, diagnostics: SilentDiagnostics())
        let text = try #require(outcome.fileText)
        #expect(Set(outcome.scaffoldedTypeNames) == ["Holder", "Drawer", "Club"])
        let declared = Self.declarations(in: text)
        #expect(declared.contains("__genNode") && declared.contains("__genPerson"))
        #expect(Set(declared).count == declared.count)
        #expect(Self.undeclared(in: text).isEmpty, "got:\n\(text)")
        #expect(text.contains("\n// extension Node: @unchecked Sendable {}\n"))
    }

    /// It can share a test target with accepted tests, and a function that is not `private` in one
    /// file makes a `private` one in another an invalid redeclaration.
    @Test("a kit suite keeps its functions to itself too")
    func kitSuite() {
        let corpus = FunctionScanner.scanCorpus(source: Self.types, file: "Types.swift")
        let shapes = TypeShapeBuilder.shapes(from: corpus.typeDecls)
        let finding = ProtocolCoverageAudit.Finding(
            typeName: "Node", coveringConformance: "Equatable", standing: .assumed,
            coveredLaws: [.equatableReflexive], declaredCoveringConformances: ["Equatable"]
        )
        let source = KitSuiteEmitter.emit(
            findings: [finding],
            shapes: Dictionary(uniqueKeysWithValues: shapes.map { ($0.name, $0) }), moduleName: "Trees"
        ).source
        #expect(Self.declarations(in: source).contains("__genNode"))
        #expect(Self.undeclared(in: source).isEmpty)
        #expect(!source.contains("\nfunc __gen"))
    }

    // MARK: - The reference oracle

    @Test("a printed oracle declares what it calls")
    func referenceOracle() throws {
        let directory = try writeDPFixture(name: "OracleRecursive", contents: Self.types + """

            enum Trees {
                /// Returns the number of nodes directly below the node.
                static func count(_ holder: Holder) -> Int { holder.root.kids.count }
            }
            struct Holder { let root: Node }
            """)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recording = DPRecordingOutput()
        try SwiftInferCommand.Discover.run(
            directory: directory,
            output: recording,
            includePossible: true,
            docstringAdvice: true,
            seedManifest: SeedManifest(seeds: [.init(file: "Source.swift", line: 1, symbol: "count")]),
            diagnostics: SilentDiagnostics()
        )
        let block = DiscoverDocstringAdviceSeedFocusTests.mainBlock(of: recording.text)
        #expect(Self.declarations(in: block) == ["__genNode"], "got:\n\(block)")
        #expect(Self.undeclared(in: block).isEmpty)
        #expect(block.contains("extension Node: @unchecked Sendable {}"), "the function draws it; got:\n\(block)")
    }
}
