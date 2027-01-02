import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #875 — a law that pairs functions of two types calls each on its own type.
///
/// Both used to be called on the first. Where that type had a function of the second's name, as one
/// version of a codec has of the next, `verify` ran a pair nobody had suggested and said that the
/// suggested one holds. The run itself is in `Specs/Features/verify/one_rule.feature`.
@Suite("Verify — each function of a pair is called on the type that declares it")
struct CrossTypePairVerifyTests {

    private typealias Verify = SwiftInferCommand.Verify

    private final class SilentDiagnostics: DiagnosticOutput, @unchecked Sendable {
        func writeDiagnostic(_: String) { /* discarded */ }
    }

    /// The report's two pairs, and a writer and a reader in an outer type.
    private static let source = """
        public enum CodecV1 {
            public static func encode(_ value: Int) -> UInt { UInt(bitPattern: value) }
            public static func decode(_ raw: UInt) -> Int { Int(bitPattern: raw) }
        }

        public enum CodecV2 {
            public static func encode(_ value: Int) -> UInt { ~UInt(bitPattern: value) }
            public static func decode(_ raw: UInt) -> Int { Int(bitPattern: ~raw) }
        }

        public enum Flags {
            public struct FlagWriter {
                public static func serialize(_ flags: [Bool]) -> UInt8 { flags.isEmpty ? 0 : 1 }
            }

            public struct FlagReader {
                public static func deserialize(_ byte: UInt8) -> [Bool] { byte == 0 ? [] : [true] }
            }
        }
        """

    private static func indexEntries() throws -> [SemanticIndexEntry] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cross-type-pair-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("Sources/Toy")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try Data("// swift-tools-version: 6.2\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
        try source.write(to: sources.appendingPathComponent("Toy.swift"), atomically: true, encoding: .utf8)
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
        return index.entries.filter { $0.templateName == "round-trip" }
    }

    private static func entry(
        owner: FunctionOwner?,
        template: String = "round-trip",
        primary: String = "encode(_:)",
        secondary: String = "decode(_:)",
        type: String? = "CodecV1",
        isInstanceMethod: Bool = false,
        blocker: String? = nil
    ) -> SemanticIndexEntry {
        SemanticIndexEntry(
            identityHash: "0x5E8CD81363F1E23A",
            templateName: template,
            score: 50,
            tier: "Likely",
            primaryFunctionName: primary,
            location: "Sources/Toy/Toy.swift:2",
            firstSeenAt: "2027-01-01T00:00:00Z",
            lastSeenAt: "2027-01-01T00:00:00Z",
            typeName: type,
            secondaryFunctionName: secondary,
            secondaryOwner: owner,
            isInstanceMethod: isInstanceMethod,
            parameterTypeNames: ["Int"],
            structuralBlocker: blocker
        )
    }

    private static func calls(_ entry: SemanticIndexEntry) throws -> [String] {
        try Verify.resolveFunctionCalls(for: entry).expressions
    }

    // MARK: - From source to the two calls

    @Test("every pairing of the two codecs calls the two functions it names")
    func codecPairsCallWhatTheyName() throws {
        let calls = try Self.indexEntries().filter { $0.typeName?.hasPrefix("Codec") == true }.map(Self.calls)
        #expect(Set(calls) == [
            ["CodecV1.encode", "CodecV1.decode"], ["CodecV2.encode", "CodecV2.decode"],
            ["CodecV1.encode", "CodecV2.decode"], ["CodecV1.decode", "CodecV2.encode"],
        ])
    }

    @Test("a correct pair of two nested types is called by their full names")
    func nestedWriterAndReader() throws {
        let entry = try #require(Self.indexEntries().first { $0.typeName == "FlagWriter" })
        #expect(try Self.calls(entry) == ["Flags.FlagWriter.serialize", "Flags.FlagReader.deserialize"])
    }

    // MARK: - The shapes a second function can have

    @Test("a second function outside any type is called by its name alone")
    func freeSecondFunction() throws {
        #expect(try Self.calls(Self.entry(owner: FunctionOwner(qualifiedTypeName: nil)))
            == ["CodecV1.encode", "decode"])
    }

    @Test("a method of the same name on another type isn't taken for the first one")
    func sameNameOnAnotherType() throws {
        let other = FunctionOwner(qualifiedTypeName: "CodecV2")
        let methods = Self.entry(
            owner: other, primary: "flipped()", secondary: "flipped()", isInstanceMethod: true
        )
        #expect(try Self.calls(methods) == ["{ $0.flipped() }", "{ $0.flipped() }"])
        let mixed = Self.entry(
            owner: other, primary: "convert(_:)", secondary: "convert(_:)", isInstanceMethod: true
        )
        #expect(try Self.calls(mixed) == ["{ $0.convert($1) }", "CodecV2.convert"])
    }

    /// `exp` and `log` are in the curated table, which used to be asked before the row was.
    @Test("a curated name doesn't change which function is called")
    func curatedNameOnAnotherType() throws {
        let entry = Self.entry(
            owner: FunctionOwner(qualifiedTypeName: "CodecV2"), primary: "exp(_:)", secondary: "log(_:)"
        )
        #expect(try Self.calls(entry) == ["CodecV1.exp", "CodecV2.log"])
    }

    @Test("the other law about two functions does the same")
    func differentialPair() throws {
        let entry = Self.entry(
            owner: FunctionOwner(qualifiedTypeName: "CodecV2"), template: "differential-equivalence",
            primary: "sortSlow(_:)", secondary: "sort(_:)"
        )
        #expect(try Self.calls(entry) == ["CodecV1.sortSlow", "CodecV2.sort"])
    }

    @Test("so does the older route for floating-point carriers")
    func hardcodedCarrier() throws {
        let entry = Self.entry(owner: FunctionOwner(qualifiedTypeName: "CodecV2"), type: "Double")
        #expect(try RoundTripPairResolver.resolve(entry).inverseCall == "CodecV2.decode")
        #expect(throws: VerifyError.self) {
            try RoundTripPairResolver.resolve(Self.entry(owner: nil, type: "Double"))
        }
    }

    @Test("the program imports the second type's module")
    func importsTheSecondModule() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cross-type-modules-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let reading = root.appendingPathComponent("Sources/Reading")
        try FileManager.default.createDirectory(at: reading, withIntermediateDirectories: true)
        let location = reading.appendingPathComponent("Outer.swift").path + ":3"
        let modules = Verify.wiring(
            for: Self.entry(owner: FunctionOwner(qualifiedTypeName: "Outer.FlagReader", location: location)),
            explicitTarget: "Toy",
            packageRoot: root
        ).extraImports
        #expect(modules == ["@testable Toy", "@testable Reading"])
    }

    // MARK: - An index from before the column

    /// Nothing in such a row says whether the pair is of one type or of two, so neither runs.
    @Test(
        "a row that doesn't record the second type is stale, and no call is guessed",
        arguments: ["round-trip", "differential-equivalence"]
    )
    func oldRowIsStale(template: String) throws {
        let error = #expect(throws: VerifyError.self) {
            try Self.calls(Self.entry(owner: nil, template: template))
        }
        guard case .staleIndexEntry = error else {
            Issue.record("expected .staleIndexEntry, got \(String(describing: error))")
            return
        }
        #expect(error?.description.contains("swift-infer index") == true)
    }

    @Test("an old row with only the first function's name gets a curated inverse for a number type alone")
    func oldRowWithoutASecondName() throws {
        var entry = Self.entry(owner: nil, primary: "exp(_:)")
        entry.secondaryFunctionName = nil
        #expect(throws: VerifyError.self) { try Self.calls(entry) }
        entry.typeName = "Complex"
        #expect(try Self.calls(entry) == ["Complex.exp", "Complex.log"])
    }

    @Test("an old row about a method read off the first result needs no type")
    func oldRowWithAnArgumentFreeInverse() throws {
        #expect(try Self.calls(Self.entry(owner: nil, secondary: "serialized()"))
            == ["CodecV1.encode", "{ $0.serialized() }"])
    }

    @Test("accept-check says that it can't check an old row, not that the rule still passes")
    func acceptCheckOnAnOldRow() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cross-type-accept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent("index.json")
        try IndexStore.save(
            IndexStore.Index(updatedAt: "2027-01-01T00:00:00Z", entries: [Self.entry(owner: nil)]), to: path
        )
        let result = SwiftInferCommand.AcceptCheck.checkOne(
            record: DecisionRecord(
                identityHash: "5E8CD81363F1E23A", template: "round-trip", scoreAtDecision: 50,
                tier: .likely, decision: .accepted, timestamp: Date(timeIntervalSince1970: 1_798_761_600)
            ),
            budgetString: "small",
            indexPathOverride: path.path,
            workingDirectory: root
        )
        #expect(result.kind == .error)
        #expect(result.detail?.contains("Re-run `swift-infer index --target <X>`") == true, "\(result.detail ?? "")")
    }

    // MARK: - The survey still leaves them out, and says why

    @Test("a survey leaves out two codecs' pairs for a reason that is true, and tries a writer and a reader")
    func surveyDecline() throws {
        let entries = try Self.indexEntries()
        let crossed = try #require(entries.first {
            $0.typeName == "CodecV1" && $0.secondaryOwner?.qualifiedTypeName == "CodecV2"
        })
        #expect(crossed.structuralBlocker == StructuralBlocker.crossTypePairReason)
        let detail = try #require(
            Verify.structurallyBlockedRecord(for: crossed, context: Verify.recordContext(for: crossed))?.outcomeDetail
        )
        #expect(!detail.contains("type-check"), "verify --suggestion runs this very pair")
        #expect(UnverifiableCause.classify(detail: detail) == .crossTypePair)
        #expect(UnverifiableCause.crossTypePair.remedy.contains("verify --suggestion"))

        let paired = try #require(entries.first { $0.typeName == "FlagWriter" })
        #expect(paired.structuralBlocker == nil)
    }

    @Test(
        "an old row's reason is replaced too",
        arguments: [
            "Cross-type round-trip pair: forward in A, reverse in B — property cannot type-check across distinct "
                + "containing types (cycle-1 calibration)",
            "The two halves live in different types (A vs B) — a variant is usually declared beside its reference",
        ]
    )
    func oldReasonIsReplaced(blocker: String) {
        let entry = Self.entry(owner: nil, blocker: blocker)
        let record = Verify.structurallyBlockedRecord(for: entry, context: Verify.recordContext(for: entry))
        #expect(record?.outcomeDetail == "cross-type-pair: \(StructuralBlocker.crossTypePairReason)")
    }
}
