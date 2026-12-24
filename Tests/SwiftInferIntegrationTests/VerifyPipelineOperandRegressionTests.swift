import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// The regression test `verify --emit-regression` writes for a refuted `a.merge(with: b)`: built and
/// run, not read. It used to state `f(f(value)) == f(value)`, a law with no operand, over the text
/// `Bag(…) | operand: Bag(…)`, and did not compile.
///
/// Lands in batch 3 through the `VerifyPipeline` name. Three `swift` builds.
@Suite("Verify pipeline — the regression test for a refuted operand law", .tags(.subprocess))
struct VerifyPipelineOperandRegressionTests {

    private static let module = "OperandRegressionCorpus"

    /// `merged` decides the law: appending breaks it, a union keeps it.
    private static func subject(merged: String) -> String {
        """
        public struct Bag: Equatable, Sendable {
            public enum Mark: Equatable, Sendable { case plain, named(label: String) }
            public let items: [Int]
            public let mark: Mark?
            public init(items: [Int], mark: Mark?) {
                self.items = items
                self.mark = mark
            }
            public func merge(with other: Bag) -> Bag {
                Bag(items: \(merged), mark: mark)
            }
        }
        """
    }

    private static let appending = subject(merged: "items + other.items")
    private static let absorbing = subject(merged: "items + other.items.filter { !items.contains($0) }")

    private static let shapes: [String: IndexedTypeShape] = {
        let decls = FunctionScanner.scanCorpus(source: appending, file: "Bag.swift").typeDecls
        return Dictionary(uniqueKeysWithValues: TypeShapeBuilder.shapes(from: decls).map {
            ($0.name, IndexedTypeShape(from: $0))
        })
    }()

    private static let entry = SemanticIndexEntry(
        identityHash: "0x00000000000000B1", templateName: "idempotence", score: 60, tier: "Likely",
        primaryFunctionName: "merge(with:)", location: "Bag.swift:1",
        firstSeenAt: "2026-12-23T00:00:00Z", lastSeenAt: "2026-12-23T00:00:00Z",
        typeName: "Bag", typeShape: shapes["Bag"], carrierTypeName: "Bag",
        isInstanceMethod: true, returnsSelfType: true
    )

    @Test("it compiles, fails on the refuted law, and passes once the subject is fixed")
    func writtenTestCompilesAndFails() throws {
        let parent = try VerifyPipelineIntegrationFixture.makeWorkdir()
        defer { VerifyPipelineIntegrationFixture.cleanUp(parent) }
        let root = try CorpusPackager.package(
            moduleName: Self.module,
            sourceFiles: [.init(name: "Bag.swift", contents: Self.appending)],
            into: parent
        )
        let record = SwiftInferCommand.Verify.surveyRecord(
            for: Self.entry,
            packageRoot: root,
            config: .init(
                budget: .small, corpusModuleName: Self.module, corpusProductName: Self.module,
                emitRegression: true, allShapes: Self.shapes
            )
        )
        #expect(record.outcome == .measuredDefaultFails, "\(record.outcomeDetail ?? "")")

        let generated = root.appendingPathComponent("Tests/Generated/SwiftInfer/idempotence")
        let names = try FileManager.default.contentsOfDirectory(atPath: generated.path)
        let written = try String(
            contentsOf: generated.appendingPathComponent(try #require(names.first)), encoding: .utf8
        )
        try Self.adopt(written, in: root)

        let refuted = try Self.swiftTest(root)
        #expect(refuted.contains("Build complete!"), "\(written)\n\(refuted)")
        #expect(refuted.contains("Expectation failed: "), "\(written)\n\(refuted)")
        #expect(refuted.contains("value.merge(with: operand).merge(with: operand)"), "\(refuted)")

        // The control: the test is about the law, so a `merge` that absorbs passes it.
        try Self.absorbing.write(
            to: root.appendingPathComponent("Sources/\(Self.module)/Bag.swift"), atomically: true, encoding: .utf8
        )
        let fixed = try Self.swiftTest(root)
        #expect(fixed.contains("Test run with 1 test") && fixed.contains("passed"), "\(fixed)")
        #expect(!fixed.contains("Expectation failed"), "\(fixed)")
    }

    /// What the file's header tells its reader to do: move it into a test target and add the import.
    private static func adopt(_ written: String, in root: URL) throws {
        let tests = root.appendingPathComponent("Tests/\(module)Tests")
        try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
        try "@testable import \(module)\n\(written)\n".write(
            to: tests.appendingPathComponent("Regression.swift"), atomically: true, encoding: .utf8
        )
        try """
        // swift-tools-version: 6.1
        import PackageDescription
        let package = Package(
            name: "\(module)", platforms: [.macOS(.v14)],
            products: [.library(name: "\(module)", targets: ["\(module)"])],
            targets: [
                .target(name: "\(module)"),
                .testTarget(name: "\(module)Tests", dependencies: ["\(module)"]),
            ]
        )
        """.write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
    }

    /// `swift test`'s output, both streams: the build's errors and the run's failures.
    private static func swiftTest(_ root: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift", "test", "--package-path", root.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
