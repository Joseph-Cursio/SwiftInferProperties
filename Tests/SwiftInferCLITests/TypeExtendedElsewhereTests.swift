import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #875, #880 — which target a type's name belongs to, for a law's calls and its imports.
///
/// A target declares a type of that name, adds to another target's, or has a private one that only
/// the file it is in can use. Only the first makes the name that target's own.
@Suite("Verify — a type's name is its target's only where the law can use that type")
struct TypeExtendedElsewhereTests {

    private typealias Verify = SwiftInferCommand.Verify

    private static let money = "public struct Money: Equatable { public var cents: Int; public init(cents: Int) {} }"

    private static let functions = """
        static func normalize(_ money: Money) -> Money { money }
        static func encode(_ value: Money) -> Int { value.cents }
        static func decode(_ raw: Int) -> Money { Money(cents: raw) }
        """

    /// What the survey imports and calls for the `template` row of a package.
    private static func run(
        _ template: String, of targets: [String: [String: String]]
    ) throws -> (imports: [String], calls: [String]) {
        let package = try IndexTargetPackage(targets)
        let index = try package.index().index
        let row = try #require(index.entries.first { $0.templateName == template })
        let imports = Verify.surveyWiring(
            for: row, corpusModuleName: nil, corpusProductName: nil, packageRoot: package.root,
            shapes: index.typeShapes, sourceFiles: index.sourceFileByTypeName
        ).extraImports
        let called = Verify.callingThroughModules(row, imports: imports, packageRoot: package.root)
        return (imports, try Verify.resolveFunctionCalls(for: called).expressions)
    }

    /// `Util.Money` doesn't exist where `Util` only extends `Money`.
    @Test(
        "a function that one target adds to another's type is called by the type's name alone",
        arguments: [
            ("idempotence", ["Money.normalize"]),
            ("round-trip", ["Money.encode", "Money.decode"]),
        ]
    )
    func functionsAddedToAnotherTargetsType(template: String, calls: [String]) throws {
        let util = "import Core\nextension Money {\n\(Self.functions)\n}"
        for others in [[:], ["Other.swift": "private struct Money { var text = \"\" }"]] {
            let run = try Self.run(template, of: [
                "Core": ["A.swift": Self.money], "Util": ["B.swift": util].merging(others) { first, _ in first },
            ])
            #expect(run.imports == ["@testable Util", "@testable Core"])
            #expect(run.calls == calls)
        }
    }

    @Test("so is the second function of a pair, where only that one is added elsewhere")
    func secondFunctionAddedElsewhere() throws {
        let run = try Self.run("round-trip", of: [
            "Core": ["A.swift": "public enum Codec { public static func encode(_ value: Int) -> UInt { 0 } }"],
            "Util": ["B.swift": "import Core\nextension Codec { static func decode(_ raw: UInt) -> Int { 0 } }"],
        ])
        #expect(run.imports == ["@testable Core", "@testable Util"])
        #expect(run.calls == ["Codec.encode", "Codec.decode"])
    }

    @Test("a private type of another file isn't the one the law uses, and a private one of its own file is")
    func privateNamesake() throws {
        let item = "struct Item: Equatable { var count: Int }"
        func modules(besideTheLaw: String, elsewhere: String) throws -> [String] {
            try Self.run("idempotence", of: [
                "Core": ["A.swift": "public \(item)"],
                "Util": [
                    "Law.swift": "enum Ops { static func normalize(_ item: Item) -> Item { item } }\n\(besideTheLaw)",
                    "Cache.swift": elsewhere,
                ],
            ]).imports
        }
        #expect(try modules(besideTheLaw: "", elsewhere: "private \(item)") == ["@testable Util", "@testable Core"])
        #expect(try modules(besideTheLaw: "", elsewhere: item) == ["@testable Util"])
        #expect(try modules(besideTheLaw: "private \(item)", elsewhere: "") == ["@testable Util"])
    }

    @Test("a test that `discover --interactive` writes imports the type too, past a private namesake")
    func acceptedTestImports() throws {
        let package = try IndexTargetPackage([
            "Core": ["A.swift": "public struct Item {}"],
            "Util": ["Law.swift": "enum Ops {}", "Cache.swift": "private struct Item {}"],
        ])
        let law = SourceLocation(file: package.file("Util", "Law.swift").path, line: 1, column: 1)
        let suggestion = Suggestion(
            templateName: "idempotence",
            evidence: [
                Evidence(
                    displayName: "normalize(_:)", signature: "(Item) -> Item", location: law,
                    parameterTypeNames: ["Item"]
                ),
            ],
            score: Score(signals: []),
            generator: .m1Placeholder,
            explainability: ExplainabilityBlock(whySuggested: [], whyMightBeWrong: []),
            identity: SuggestionIdentity(canonicalInput: "idempotence")
        )
        let lines = InteractiveTriage.carrierImportLines(
            for: suggestion, entryModule: "Util",
            resolving: InteractiveTriage.CarrierImports(
                typeShapesByName: [:],
                sourceFileByTypeName: ["Item": package.file("Core", "A.swift").path],
                packageRoot: package.root
            )
        )
        #expect(lines == "@testable import Core\n")
    }

    @Test("only what another file can name counts there")
    func declares() throws {
        let source = """
            private struct Hidden {}
            private func hidden() {}
            let make = { struct Local {} }
            struct Open { private func hidden() {} }
            internal func open() {}
            """
        let package = try IndexTargetPackage(["Core": ["A.swift": source]])
        let directory = package.root.appendingPathComponent("Sources/Core")
        func names(_ source: URL?) -> [String] {
            ["Hidden", "hidden", "Open", "open", "Local"].filter {
                FunctionScanner.declares($0, in: directory, seenFrom: source)
            }
        }
        #expect(names(nil) == ["Open", "open"])
        #expect(names(package.file("Core", "B.swift")) == ["Open", "open"])
        #expect(names(package.file("Core", "A.swift")) == ["Hidden", "hidden", "Open", "open"])
    }

    /// `discover` and `docc` know the row by its own names, and took the verdict for an older code's.
    @Test("a survey's verdict on a pair called through its module is stamped as the row is")
    func surveyStamp() throws {
        let writer = "public struct FlagWriter { public static func serialize(_ value: Int8) -> UInt8 { 0 } }"
        let reader = "struct FlagReader { static func deserialize(_ raw: UInt8) -> Int8 { 0 } }"
        let package = try IndexTargetPackage([
            "Core": ["A.swift": "\(writer)\nstruct FlagReader {}"], "Util": ["B.swift": reader],
        ])
        let index = try package.index().index
        let row = try #require(index.entries.first { $0.templateName == "round-trip" })
        let composed = Verify.surveyComposition(
            for: row, packageRoot: package.root,
            config: Verify.SurveyConfig(
                budget: .small, corpusModuleName: nil, corpusProductName: nil, emitRegression: false,
                allShapes: index.typeShapes, sourceFileByTypeName: index.sourceFileByTypeName
            )
        )
        guard case .member(let member) = composed else {
            Issue.record("nothing was composed: \(composed)")
            return
        }
        #expect(member.stubSource.contains("Util.FlagReader.deserialize"))
        #expect(Verify.recordContext(for: member.entry).lawDataFingerprint == row.evidenceFingerprint)
    }
}
