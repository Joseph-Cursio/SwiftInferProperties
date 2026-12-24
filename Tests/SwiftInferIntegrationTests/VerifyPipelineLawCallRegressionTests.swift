import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// The regression tests written for laws over a method, a property and a labelled function. They
/// called all of them as `Bag.f(value)`, which for a method is a curried function and did not compile.
///
/// Lands in batch 3 through the `VerifyPipeline` name. Two verify runs and one `swift test`; the
/// other call forms reuse that build over values given here.
@Suite("Verify pipeline — the regression tests for laws over methods", .tags(.subprocess))
struct VerifyPipelineLawCallRegressionTests {

    private static let module = "LawCallCorpus"

    private static let source = """
    public struct Bag: Equatable, Sendable {
        // Printed with every value, and no initializer takes it.
        public let version: Int = 1
        public var items: [Int]
        public init(items: [Int]) { self.items = items }
        public func normalized() -> Bag { Bag(items: items + [1]) }
        public var canonical: Bag { Bag(items: items + [1]) }
        public mutating func normalize() { items.append(1) }
        public func merge(_ other: Bag) -> Bag { Bag(items: items + other.items) }
        public func combine(with other: Bag) -> Bag { Bag(items: [items.count] + other.items) }
        public static func normalizing(bag: Bag) -> Bag { Bag(items: bag.items + [1]) }
    }
    """

    private static let shapes: [String: IndexedTypeShape] = {
        let decls = FunctionScanner.scanCorpus(source: source, file: "Bag.swift").typeDecls
        let defaults = ConstantDefault.byType(decls)
        return Dictionary(uniqueKeysWithValues: TypeShapeBuilder.shapes(from: decls).map {
            ($0.name, IndexedTypeShape(from: $0, constantDefaults: defaults[$0.name] ?? [:]))
        })
    }()

    private static func entry(
        _ template: String,
        _ name: String,
        isInstanceMethod: Bool = true,
        isMutatingMethod: Bool = false,
        isComputedProperty: Bool = false
    ) -> SemanticIndexEntry {
        SemanticIndexEntry(
            identityHash: "0x00000000000000C1", templateName: template, score: 60, tier: "Likely",
            primaryFunctionName: name, location: "Bag.swift:1",
            firstSeenAt: "2026-12-24T00:00:00Z", lastSeenAt: "2026-12-24T00:00:00Z",
            typeName: "Bag", typeShape: shapes["Bag"], carrierTypeName: "Bag",
            isInstanceMethod: isInstanceMethod, isMutatingMethod: isMutatingMethod,
            isNullary: !name.contains(":"), returnsSelfType: !isMutatingMethod,
            isComputedProperty: isComputedProperty
        )
    }

    @Test("each compiles and fails on the law that was refuted")
    func writtenTestsCompileAndFail() throws {
        let parent = try VerifyPipelineIntegrationFixture.makeWorkdir()
        defer { VerifyPipelineIntegrationFixture.cleanUp(parent) }
        let root = try CorpusPackager.package(
            moduleName: Self.module, sourceFiles: [.init(name: "Bag.swift", contents: Self.source)], into: parent
        )
        for entry in [Self.entry("idempotence", "normalized()"), Self.entry("commutativity", "merge(_:)")] {
            let record = Self.verify(entry, root: root)
            #expect(record.outcome == .measuredDefaultFails, "\(record.outcomeDetail ?? "")")
        }
        for (entry, printed) in [
            (Self.entry("associativity", "combine(with:)"),
             "(M.Bag(version: 1, items: [1]), M.Bag(version: 1, items: []), M.Bag(version: 1, items: []))"),
            (Self.entry("idempotence", "canonical()", isComputedProperty: true), "M.Bag(version: 1, items: [])"),
            (Self.entry("idempotence", "normalize()", isMutatingMethod: true), "M.Bag(version: 1, items: [])"),
            (Self.entry("idempotence", "normalizing(bag:)", isInstanceMethod: false), "M.Bag(version: 1, items: [])"),
        ] {
            let detail = DefaultFailDetail(
                trial: 0, input: "shown", forwardResult: "", inverseResult: "", inputSource: printed
            )
            #expect(SwiftInferCommand.Verify.emitRegressionTest(
                entry: entry, detail: detail, packageRoot: root, allShapes: Self.shapes
            ) != nil)
        }

        let written = try WrittenRegressionTests.adopt(in: root, module: Self.module)
        #expect(written.count == 6)
        let output = try WrittenRegressionTests.run(root)
        #expect(output.contains("Build complete!"), "\(written)\n\(output)")
        for law in [
            "value.normalized().normalized() == value.normalized()",
            "pair.0.merge(pair.1) == pair.1.merge(pair.0)",
            "triple.0.combine(with: triple.1).combine(with: triple.2) == "
                + "triple.0.combine(with: triple.1.combine(with: triple.2))",
            "value.canonical.canonical == value.canonical",
            "twice == once",
            "Bag.normalizing(bag: Bag.normalizing(bag: value)) == Bag.normalizing(bag: value)",
        ] {
            #expect(output.contains("Expectation failed: \(law)"), "\(law)\n\(output)")
        }
    }

    private static func verify(_ entry: SemanticIndexEntry, root: URL) -> SwiftInferCommand.Verify.SurveyRecord {
        SwiftInferCommand.Verify.surveyRecord(
            for: entry,
            packageRoot: root,
            config: .init(
                budget: .small, corpusModuleName: module, corpusProductName: module,
                emitRegression: true, allShapes: shapes
            )
        )
    }
}
