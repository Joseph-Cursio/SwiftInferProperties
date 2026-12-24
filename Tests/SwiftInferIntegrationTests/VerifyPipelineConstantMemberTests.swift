import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// `let version: Int = 1` is not a parameter of the synthesized initializer. The derived generator
/// passed it, so the verifier for such a struct did not build and no law about it was checked.
@Suite("Verify pipeline — a struct holding a constant gets a generator that builds", .tags(.subprocess))
struct VerifyPipelineConstantMemberTests {

    private static let module = "ConstantMemberCorpus"

    private static let source = """
    public struct Tally: Equatable, Sendable {
        let version: Int = 1
        var count: Int
        func incremented() -> Tally { Tally(count: count &+ 1) }
    }
    """

    @Test("the law is checked, over the member that varies")
    func constantMemberIsVerified() throws {
        let decls = FunctionScanner.scanCorpus(source: Self.source, file: "Tally.swift").typeDecls
        let shapes = Dictionary(uniqueKeysWithValues: TypeShapeBuilder.shapes(from: decls).map {
            ($0.name, IndexedTypeShape(from: $0))
        })
        let parent = try VerifyPipelineIntegrationFixture.makeWorkdir()
        defer { VerifyPipelineIntegrationFixture.cleanUp(parent) }
        let root = try CorpusPackager.package(
            moduleName: Self.module, sourceFiles: [.init(name: "Tally.swift", contents: Self.source)], into: parent
        )
        let file = root.appendingPathComponent("Sources/\(Self.module)/Tally.swift")
        try #require(FileManager.default.fileExists(atPath: file.path))
        let record = SwiftInferCommand.Verify.surveyRecord(
            for: SemanticIndexEntry(
                identityHash: "0x00000000000000C2", templateName: "idempotence", score: 60, tier: "Likely",
                primaryFunctionName: "incremented()", location: file.path + ":4",
                firstSeenAt: "2026-12-24T00:00:00Z", lastSeenAt: "2026-12-24T00:00:00Z",
                typeName: "Tally", typeShape: shapes["Tally"], carrierTypeName: "Tally",
                isInstanceMethod: true, isNullary: true, returnsSelfType: true
            ),
            packageRoot: root,
            // No corpus module, so the target is inferred and imported with `@testable`: the synthesized
            // initializer is internal.
            config: .init(
                budget: .small, corpusModuleName: nil, corpusProductName: nil, emitRegression: false, allShapes: shapes
            )
        )
        // Refuted, not merely built: `count` was drawn, and the law is false of it.
        #expect(record.outcome == .measuredDefaultFails, "\(record.outcomeDetail ?? "")")
        #expect(record.counterexample?.contains("version: 1, count: ") == true, "\(record.counterexample ?? "")")
    }
}
