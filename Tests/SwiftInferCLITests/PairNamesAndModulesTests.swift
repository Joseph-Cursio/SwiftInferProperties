import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #875 — what runs is the pair the suggestion names, argument labels and modules included.
///
/// `decode(legacy:)` was called as `decode`, which is the `decode(_:)` beside it. And two targets can
/// each have a type of one name, so its name alone doesn't say which module to import.
@Suite("Verify — a pair is called by its full names, from its own modules")
struct PairNamesAndModulesTests {

    private typealias Verify = SwiftInferCommand.Verify

    private final class SilentDiagnostics: DiagnosticOutput, @unchecked Sendable {
        func writeDiagnostic(_: String) { /* discarded */ }
    }

    /// A package of these files, by their paths below `Sources`.
    private static func withPackage<Value>(_ files: [String: String], _ body: (URL) throws -> Value) throws -> Value {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pair-names-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (path, source) in files {
            let file = root.appendingPathComponent("Sources").appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(source.utf8).write(to: file)
        }
        try Data("// swift-tools-version: 6.2\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
        return try body(root)
    }

    private static func index(_ root: URL) throws -> IndexStore.Index {
        try SwiftInferCommand.Index.performIndex(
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
        ).index
    }

    private static func entry(
        secondary: String,
        primary: String = "encode(_:)",
        type: String? = "Codec",
        owner: String? = "Codec",
        template: String = "round-trip",
        isInstanceMethod: Bool = false,
        bodies: String? = nil
    ) -> SemanticIndexEntry {
        SemanticIndexEntry(
            identityHash: "0x5E8CD81363F1E23A", templateName: template, score: 50, tier: "Likely",
            primaryFunctionName: primary, location: "Sources/Toy/Toy.swift:2",
            firstSeenAt: "2027-01-01T00:00:00Z", lastSeenAt: "2027-01-01T00:00:00Z",
            typeName: type,
            secondaryFunctionName: secondary,
            secondaryOwner: FunctionOwner(qualifiedTypeName: owner),
            isInstanceMethod: isInstanceMethod,
            subjectFingerprint: bodies
        )
    }

    private static func calls(_ entry: SemanticIndexEntry) throws -> [String] {
        try Verify.resolveFunctionCalls(for: entry).expressions
    }

    // MARK: - Labels

    @Test("each of two decoders that differ in a label is called as itself", arguments: [false, true])
    func labelledOverload(onItsOwnType: Bool) throws {
        let decoders = """
            public static func decode(_ raw: UInt) -> Int { Int(bitPattern: raw) }
            public static func decode(legacy raw: UInt) -> Int { Int(bitPattern: ~raw) }
            """
        let encoder = "public static func encode(_ value: Int) -> UInt { UInt(bitPattern: value) }"
        let source = onItsOwnType
            ? "public enum WireEncoder {\n\(encoder)\n}\npublic enum WireDecoder {\n\(decoders)\n}"
            : "public enum Codec {\n\(encoder)\n\(decoders)\n}"
        let index = try Self.withPackage(["Toy/Toy.swift": source], Self.index)
        let calls = try index.entries.filter { $0.templateName == "round-trip" }.map(Self.calls)
        let first = onItsOwnType ? "WireEncoder.encode" : "Codec.encode"
        let second = onItsOwnType ? "WireDecoder.decode" : "Codec.decode"
        #expect(Set(calls) == [[first, second], [first, "\(second)(legacy:)"]])
    }

    @Test("the first function keeps its label, and so does one outside any type")
    func otherLabelledFunctions() throws {
        #expect(try Self.calls(Self.entry(secondary: "unpack(_:)", primary: "pack(old:)"))
            == ["Codec.pack(old:)", "Codec.unpack"])
        #expect(try Self.calls(Self.entry(secondary: "decode(legacy:)", owner: nil))
            == ["Codec.encode", "decode(legacy:)"])
        #expect(try Self.calls(Self.entry(secondary: "sort(fast:)", template: "differential-equivalence"))
            == ["Codec.encode", "Codec.sort(fast:)"])
    }

    @Test("a method isn't taken for the one that differs from it in a label")
    func instanceMethodNamesake() throws {
        let entry = Self.entry(secondary: "convert(back:)", primary: "convert(_:)", isInstanceMethod: true)
        #expect(try Self.calls(entry) == ["{ $0.convert($1) }", "Codec.convert(back:)"])
    }

    @Test("the older route for floating-point carriers keeps labels too")
    func hardcodedCarrierLabel() throws {
        let entry = Self.entry(secondary: "log(onePlus:)", primary: "exp(_:)", type: "Double", owner: "Double")
        let pair = try RoundTripPairResolver.resolve(entry)
        #expect(pair == .init(forwardCall: "Double.exp", inverseCall: "Double.log(onePlus:)"))
    }

    @Test("an operator has no label to call it by")
    func operatorName() {
        #expect(RoundTripPairResolver.reference(to: "-(operand:)", on: "Vector") == "(-)")
    }

    // MARK: - Modules

    private static let codec = """
        enum Codec {
            static func encode(_ value: Int) -> UInt { UInt(bitPattern: value) }
            static func decode(_ raw: UInt) -> Int { Int(bitPattern: raw) }
        }
        """

    /// Importing both made `Codec` ambiguous, or ran the other target's where this one's is private.
    @Test("where two targets have a type of one name, each target's pair imports that target alone")
    func oneTypeNameInTwoTargets() throws {
        let files = ["Core/A.swift": "public \(Self.codec)", "Util/B.swift": Self.codec]
        try Self.withPackage(files) { (root: URL) throws in
            let index = try Self.index(root)
            let rows = index.entries.filter { $0.templateName == "round-trip" }
            #expect(rows.compactMap(\.target).sorted() == ["Core", "Util"])
            for row in rows {
                let imports = Verify.surveyWiring(
                    for: row, corpusModuleName: nil, corpusProductName: nil, packageRoot: root,
                    shapes: index.typeShapes, sourceFiles: index.sourceFileByTypeName
                ).extraImports
                #expect(imports == ["@testable \(row.target ?? "")"])
                #expect(Verify.callingThroughModules(row, imports: imports, packageRoot: root) == row)
            }
        }
    }

    @Test(
        "a pair across two targets imports both, and names the module of what both declare",
        arguments: [
            ("", ["FlagWriter.serialize", "FlagReader.deserialize"]),
            ("struct FlagReader {}", ["FlagWriter.serialize", "Util.FlagReader.deserialize"]),
            ("extension FlagReader {}", ["FlagWriter.serialize", "FlagReader.deserialize"]),
        ]
    )
    func pairAcrossTargets(besideWriter: String, expected: [String]) throws {
        let writer = """
            public struct FlagWriter {
                public static func serialize(_ value: Int8) -> UInt8 { UInt8(bitPattern: value) }
            }
            """
        let reader = """
            public struct FlagReader {
                public static func deserialize(_ raw: UInt8) -> Int8 { Int8(bitPattern: raw) }
            }
            """
        let files = ["Core/A.swift": "\(writer)\n\(besideWriter)", "Util/B.swift": reader]
        try Self.withPackage(files) { (root: URL) throws in
            let entry = try #require(Self.index(root).entries.first { $0.typeName == "FlagWriter" })
            let imports = Verify.wiring(for: entry, explicitTarget: "Core", packageRoot: root).extraImports
            #expect(imports == ["@testable Core", "@testable Util"])
            let called = Verify.callingThroughModules(entry, imports: imports, packageRoot: root)
            #expect(try Self.calls(called) == expected)
        }
    }

    @Test("a function outside any type goes through its module when another has one of its name")
    func freeFunctionsAcrossTargets() throws {
        let decode = "func decode(_ text: String) -> Int { 0 }"
        let files = ["Core/A.swift": "public \(decode)", "Util/B.swift": decode]
        try Self.withPackage(files) { (root: URL) throws in
            var entry = Self.entry(secondary: "decode(_:)")
            entry.location = root.appendingPathComponent("Sources/Core/A.swift").path + ":1"
            entry.secondaryOwner = FunctionOwner(
                qualifiedTypeName: nil, location: root.appendingPathComponent("Sources/Util/B.swift").path + ":1"
            )
            let called = Verify.callingThroughModules(
                entry, imports: ["@testable Core", "@testable Util"], packageRoot: root
            )
            #expect(try Self.calls(called) == ["Codec.encode", "Util.decode"])
        }
    }

    // MARK: - Evidence from before

    private static func fingerprint(_ entry: SemanticIndexEntry) -> String? {
        let first = SourceLocation(file: "Toy.swift", line: 2, column: 1)
        let second = SourceLocation(file: "Toy.swift", line: 3, column: 1)
        return SubjectFingerprint.forSuggestion(
            Suggestion(
                templateName: entry.templateName,
                evidence: [
                    Evidence(
                        displayName: entry.primaryFunctionName, signature: "", location: first,
                        qualifiedTypeName: entry.typeName
                    ),
                    Evidence(
                        displayName: entry.secondaryFunctionName ?? "", signature: "", location: second,
                        qualifiedTypeName: entry.secondaryOwner?.qualifiedTypeName
                    ),
                ],
                score: Score(signals: []),
                generator: .m1Placeholder,
                explainability: ExplainabilityBlock(whySuggested: [], whyMightBeWrong: []),
                identity: SuggestionIdentity(canonicalInput: "pair"),
                carrier: entry.typeName
            ),
            byLocation: ["Toy.swift:2": "AA", "Toy.swift:3": "BB"]
        )
    }

    /// The old run may have been of another function, and nothing in the code has changed since.
    @Test("a verdict stamped before counts no longer, for the pairs that were called wrongly")
    func oldEvidenceOfAWrongCall() throws {
        let plain = Self.entry(secondary: "decode(_:)")
        let bodies = try #require(Self.fingerprint(plain))
        for (name, owner) in [("decode(_:)", "CodecV2"), ("decode(_:)", nil), ("decode(legacy:)", "Codec")] {
            let entry = Self.entry(secondary: name, owner: owner, bodies: bodies)
            #expect(entry.evidenceFingerprint != bodies)
            #expect(entry.evidenceFingerprint == Self.fingerprint(entry), "verify stamps what discover checks")
            #expect(entry.carriesLawData)
        }
        let same = Self.entry(secondary: "decode(_:)", bodies: bodies)
        #expect(same.evidenceFingerprint == bodies, "a pair that was called rightly keeps its evidence")
        #expect(!same.carriesLawData)
    }

    @Test("a survey that leaves a pair out keeps the verdict of `verify --suggestion`, until the code changes")
    func surveyKeepsAMeasuredVerdict() throws {
        try Self.withPackage(["Toy/Toy.swift": ""]) { (root: URL) throws in
            var entry = Self.entry(secondary: "decode(_:)", owner: "CodecV2", bodies: "AA")
            entry.structuralBlocker = StructuralBlocker.crossTypePairReason
            func outcomeAfterSurvey() throws -> VerifyEvidenceOutcome? {
                let record = try #require(
                    Verify.structurallyBlockedRecord(for: entry, context: Verify.recordContext(for: entry))
                )
                Verify.persistSurveyBatch([record], packageRoot: root, now: Date(timeIntervalSince1970: 1_798_761_600))
                return VerifyEvidenceStore.load(startingFrom: root).log.record(for: "5E8CD81363F1E23A")?.outcome
            }
            #expect(try outcomeAfterSurvey() == .architecturalCoveragePending)
            Verify.persistSingleRun(
                parsed: .defaultFails(
                    DefaultFailDetail(trial: 0, input: "1", forwardResult: "1", inverseResult: "2")
                ),
                evidenceEntry: entry, corpusEntry: entry, packageRoot: root, regressionPath: nil,
                persistEvidence: true, now: Date(timeIntervalSince1970: 1_798_761_601)
            )
            #expect(try outcomeAfterSurvey() == .measuredDefaultFails)
            entry.subjectFingerprint = "BB"
            #expect(try outcomeAfterSurvey() == .architecturalCoveragePending)
        }
    }

    // MARK: - What the reader is told

    @Test("a pair of two types with a private function is said to be private: no command can run it")
    func privateComesBeforeTwoTypes() {
        let signals = [
            Signal(kind: .crossTypeRoundTripPair, weight: -25, detail: "two types"),
            Signal(kind: .subjectNotVisibleToTests, weight: 0, detail: "private"),
        ]
        #expect(StructuralBlocker.reason(among: signals) == "private")
        #expect(StructuralBlocker.reason(among: [signals[0]]) == StructuralBlocker.crossTypePairReason)
    }

    @Test("the published page names the second function's type, unless it is the page's own")
    func pageNamesTheSecondType() {
        let crossed = DoccPageBuilder.algebraicProperty(Self.entry(secondary: "decode(_:)", owner: "CodecV2"))
        #expect(crossed.consequence.contains("`CodecV2.decode(_:)`"))
        let same = DoccPageBuilder.algebraicProperty(Self.entry(secondary: "decode(_:)"))
        #expect(same.consequence.contains("`decode(_:)`"))
    }

    @Test("a banked counterexample's file keeps the label and has no colon in its name")
    func bankedFileName() {
        let args = ConvertCounterexampleEngine.Args(
            template: "round-trip", callee: "Codec.pack(old:)", type: "Int", counterexample: "1",
            reverseCallee: "Codec.unpack"
        )
        #expect(args.calleeName == "Codec.pack(old)")
    }
}
