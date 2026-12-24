import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// The one-value, pair and triple regression tests `verify --emit-regression` writes: how they call
/// the function, what type they bind, and which values they decline.
/// `VerifyPipelineLawCallRegressionTests` compiles them.
@Suite("Regression tests call the function the way verify did")
struct LawCallRegressionTests {

    private static let bag = IndexedTypeShape(
        name: "Bag", kind: .struct, inheritedTypes: ["Equatable"], hasUserGen: false,
        storedMembers: [.init(name: "items", typeName: "[Int]")]
    )

    private static func entry(
        _ template: String,
        _ name: String,
        type: String? = "Bag",
        carrier: String? = nil,
        isInstanceMethod: Bool = false
    ) -> SemanticIndexEntry {
        SemanticIndexEntry(
            identityHash: "0xC1", templateName: template, score: 60, tier: "Likely",
            primaryFunctionName: name, location: "Bag.swift:1",
            firstSeenAt: "2026-12-24T00:00:00Z", lastSeenAt: "2026-12-24T00:00:00Z",
            typeName: type, carrierTypeName: carrier, isInstanceMethod: isInstanceMethod,
            isNullary: !name.contains(":"), returnsSelfType: isInstanceMethod
        )
    }

    private static func emit(
        _ entry: SemanticIndexEntry, input: String = "shown", source: String? = nil, shrunk: String? = nil
    ) throws -> (contents: String?, notes: [String]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("law-call-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let detail = DefaultFailDetail(
            trial: 0, input: input, forwardResult: "", inverseResult: "",
            shrink: shrunk.map { ShrinkTrace(minimal: $0, steps: 1) }, inputSource: source
        )
        var notes: [String] = []
        let path = SwiftInferCommand.Verify.emitRegressionTest(
            entry: entry, detail: detail, packageRoot: root, allShapes: ["Bag": bag]
        ) { notes.append($0) }
        return (try path.map { try String(contentsOf: $0, encoding: .utf8) }, notes)
    }

    @Test("a static or free function keeps its form, and gains the labels its call needs")
    func functions() throws {
        let pair = "(M.Bag(items: []), M.Bag(items: [1]))"
        let labelled = try #require(
            try Self.emit(Self.entry("commutativity", "join(_:to:)"), source: pair).contents
        )
        #expect(labelled.contains("Bag.join(pair.0, to: pair.1) == Bag.join(pair.1, to: pair.0)"), "\(labelled)")
        let plain = try #require(
            try Self.emit(Self.entry("idempotence", "tidy(_:)"), source: "M.Bag(items: [])").contents
        )
        #expect(plain.contains("Bag.tidy(Bag.tidy(value)) == Bag.tidy(value)"), "\(plain)")
        let infix = try #require(
            try Self.emit(Self.entry("commutativity", "+(lhs:rhs:)"), source: pair).contents
        )
        #expect(infix.contains("(+)(pair.0, pair.1) == (+)(pair.1, pair.0)"), "\(infix)")
    }

    @Test("the value has the type the law ranges over, not the type that declares the function")
    func carrierType() throws {
        for owner in ["Text", nil] {
            let written = try #require(
                try Self.emit(
                    Self.entry("idempotence", "shout(_:)", type: owner, carrier: "String"), source: #""a\"b""#
                ).contents
            )
            #expect(written.contains(#"let value: String = "a\"b""#), "\(written)")
        }
    }

    @Test("a shrunk counterexample is preferred")
    func shrunk() throws {
        let written = try #require(
            try Self.emit(
                Self.entry("commutativity", "less(_:_:)", carrier: "Int"), source: "(99, 98)", shrunk: "(0, -1)"
            ).contents
        )
        #expect(written.contains("let pair: (Int, Int) = (0, -1)"), "\(written)")
    }

    @Test("a string printed without its quotes is still banked")
    func unquotedString() throws {
        let entry = Self.entry("idempotence", "shout(_:)", type: "Text", carrier: "String")
        let written = try #require(try Self.emit(entry, input: "  -").contents)
        #expect(written.contains(#"let value: String = "  -""#), "\(written)")
    }

    @Test("a value with no source writes no test and says so", arguments: [
        ("Bag", "a bag of 3"), ("Double", "nan"), ("Complex<Double>", "inf"), ("Elsewhere", "Elsewhere(1)"),
    ])
    func declines(carrier: String, printed: String) throws {
        let (contents, notes) = try Self.emit(
            Self.entry("idempotence", "tidy(_:)", carrier: carrier), source: printed
        )
        #expect(contents == nil)
        #expect(notes.first?.contains("cannot be written as Swift source: \(printed)") == true, "\(notes)")
    }

    @Test("a law on a collection's indices is not banked without the collection")
    func indexMonotonicity() throws {
        let entry = Self.entry(
            "monotonicity", "index(after:)", type: "Deque<Int>", carrier: "Deque<Int>", isInstanceMethod: true
        )
        let (contents, notes) = try Self.emit(entry, input: "(0, 1)")
        #expect(contents == nil)
        #expect(notes.count == 1)
    }

    @Test("values from the collections and numerics the verifier generates", arguments: [
        ("OrderedSet<Int>", "[2, 1]", "[2, 1]"), ("Deque<Int>", "[]", "[]"),
        ("OrderedDictionary<Int, Int>", "[2: 1]", "[2: 1]"), ("Complex<Double>", "(1.0, -2.5)", "Complex(1.0, -2.5)"),
        ("(Bag, Int)", "(M.Bag(items: []), 4)", "(Bag(items: []), 4)"),
    ])
    func writes(type: String, printed: String, source: String) {
        #expect(CounterexampleSource(shapes: ["Bag": Self.bag]).expression(for: printed, ofType: type) == source)
    }

    @Test("a refuted codable round trip reports the JSON and what came back")
    func codableReport() throws {
        let stdout = """
        VERIFY_DEFAULT_RESULT: FAIL
        VERIFY_DEFAULT_TRIAL: 0
        VERIFY_DEFAULT_INPUT: Bag(items: [1])
        VERIFY_DEFAULT_FORWARD: {"items":[1]}
        VERIFY_DEFAULT_INVERSE: Bag(items: [])
        """
        let rendered = VerifyResultRenderer.render(
            VerifyResultParser.parse(.init(exitCode: 1, stdout: stdout, stderr: "")),
            context: .init(
                templateName: "codable-round-trip", forwardName: "encode(to:)", inverseName: "init(from:)",
                carrierType: "Bag", equality: .exact
            )
        )
        #expect(rendered.contains(#"encode(to:)(input)  = {"items":[1]}"#), "\(rendered)")
        #expect(rendered.contains("= Bag(items: [])"))
    }
}
