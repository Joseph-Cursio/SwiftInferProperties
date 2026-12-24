import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// A `let` with a default value is read from source, and is still known when `verify` reads the index.
@Suite("Constant defaults — recorded in the index, for the test verify writes")
struct ConstantDefaultIndexTests {

    private struct SilentDiagnostics: DiagnosticOutput {
        func writeDiagnostic(_: String) { /* discarded */ }
    }

    private static let source = """
        public struct Bag: Equatable {
            let version: Int = 1
            let stamp: Int = Int.random(in: 0 ... 9)
            static let limit: Int = 3
            var count: Int = 0
            public struct Label: Equatable { let prefix: String = "#", text: String }
            public func normalized() -> Bag { self }
        }
        """

    @Test("a literal, a computed value, and neither are told apart")
    func reachesTheIndex() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("constant-defaults-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("Sources").appendingPathComponent("Toy")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try Data("// swift-tools-version: 6.2\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
        try Self.source.write(to: sources.appendingPathComponent("Bag.swift"), atomically: true, encoding: .utf8)

        let (index, _) = try SwiftInferCommand.Index.performIndex(
            IndexInputs(
                scanDirectory: root.appendingPathComponent("Sources"),
                includePossible: true,
                explicitVocabularyPath: nil,
                explicitConfigPath: nil,
                explicitTestDirPath: nil,
                packsOverride: nil,
                dryRun: true
            ),
            diagnostics: SilentDiagnostics()
        )
        let stored = try JSONDecoder().decode(IndexStore.Index.self, from: JSONEncoder().encode(index))
        let bag = try #require(stored.typeShapes["Bag"])
        #expect(bag.storedMembers.map(\.name) == ["version", "stamp", "count"])
        #expect(bag.storedMembers.map(\.constantDefault) == [.literal, .computed, nil])
        let label = try #require(stored.typeShapes["Bag.Label"])
        #expect(label.storedMembers.map(\.constantDefault) == [.literal, nil])
    }

    @Test("a member stored before the field existed still decodes")
    func olderIndexDecodes() throws {
        let member = try JSONDecoder().decode(
            IndexedTypeShape.StoredMember.self, from: Data(#"{"name": "count", "typeName": "Int"}"#.utf8)
        )
        #expect(member == IndexedTypeShape.StoredMember(name: "count", typeName: "Int"))
    }
}
