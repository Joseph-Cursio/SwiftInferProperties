import Foundation
import Testing

@testable import SwiftInferCLI
@testable import SwiftInferCore

/// The regression test written for a refuted `a.merge(with: b)`, and the values it is written from.
/// `VerifyPipelineOperandRegressionTests` builds and runs one; these read the text.
@Suite("Operand regression — the law and both values, or a note")
struct OperandRegressionTests {

    private static let source = """
    struct Bag {
        enum Mark { case plain, named(label: String), pair(Int, Double) }
        let items: [Int]
        let mark: Mark?
        init(items: [Int], mark: Mark?) { self.items = items; self.mark = mark }
    }
    struct Synthesized { let count: Int; var names: Set<String>; let table: [String: Bool] }
    struct Hidden { let count: Int; private var cache: Int }
    struct Renamed { let count: Int; init(total: Int) { count = total } }
    struct Failable { let count: Int; init?(count: Int) { self.count = count } }
    struct Wrapper { let raw: UInt8; init(_ raw: UInt8) { self.raw = raw } }
    struct Span {
        let seconds: Int
        init(_ minutes: Int) { seconds = minutes * 60 }
        init(seconds: Int) { self.seconds = seconds }
    }
    struct Versioned {
        let version: Int = -1, tags: [String: [Bool]] = ["a": [true]]
        private let note: String? = nil
        var count: Int
        var extra: Int = 4
    }
    struct Declared { let version: Int = 1; let count: Int; init(_ count: Int) { self.count = count } }
    struct Constant { let version: Int = 1 }
    struct Holder { let inner: Versioned }
    struct Identified { let id: Int = Int.random(in: 0 ... 9); var count: Int }
    struct Labelled { let name: String = "\\(Int.random(in: 0 ... 9))"; var count: Int }
    struct Stamped { let at: Date }
    enum Namespace { final class Box {} }
    """

    private static let shapes: [String: IndexedTypeShape] = {
        let decls = FunctionScanner.scanCorpus(source: source, file: "Bag.swift").typeDecls
        let scanned = TypeShapeBuilder.shapes(from: decls)
        let defaults = ConstantDefault.byType(decls)
        return Dictionary(uniqueKeysWithValues: scanned.map {
            ($0.name, IndexedTypeShape(from: $0, constantDefaults: defaults[$0.name] ?? [:]))
        })
    }()

    // MARK: - Values

    @Test("a printed value becomes an expression that builds it", arguments: [
        ("-3", "Int", "-3"),
        ("\"a \\\"b\\\"\\n\"", "String", "\"a \\\"b\\\"\\n\""),
        ("1e-05", "Double", "1e-05"),
        ("nil", "Int?", "nil"),
        ("Optional([1, 2])", "[Int]?", ".some([1, 2])"),
        ("Optional(nil)", "Int??", ".some(nil)"),
        ("M.Bag(items: [1], mark: nil)", "Bag", "Bag(items: [1], mark: nil)"),
        ("M.Bag(items: [], mark: Optional(M.Bag.Mark.plain))", "Bag",
         "Bag(items: [], mark: .some(Bag.Mark.plain))"),
        ("M.Bag.Mark.named(label: \"x\")", "Bag.Mark", "Bag.Mark.named(label: \"x\")"),
        ("M.Bag.Mark.pair(1, -2.5)", "Bag.Mark", "Bag.Mark.pair(1, -2.5)"),
        ("M.Synthesized(count: 1, names: Set([\"a\"]), table: [:])", "Synthesized",
         "Synthesized(count: 1, names: Set([\"a\"]), table: [:])"),
        ("M.Wrapper(raw: 7)", "Wrapper", "Wrapper(7)"),
        ("M.Span(seconds: 1)", "Span", "Span(seconds: 1)"),
        // No initializer takes a `let` that already has a value.
        ("M.Versioned(version: -1, tags: [\"a\": [true]], note: nil, count: 5, extra: 4)", "Versioned",
         "Versioned(count: 5, extra: 4)"),
        ("M.Declared(version: 1, count: 5)", "Declared", "Declared(5)"),
        ("M.Constant(version: 1)", "Constant", "Constant()"),
        ("M.Holder(inner: M.Versioned(version: -1, tags: [\"a\": [true]], note: nil, count: 5, extra: 4))", "Holder",
         "Holder(inner: Versioned(count: 5, extra: 4))"),
    ])
    func writes(printed: String, type: String, expected: String) {
        #expect(CounterexampleSource(shapes: Self.shapes).expression(for: printed, ofType: type) == expected)
    }

    @Test("a value that no expression is known to build declines", arguments: [
        ("nan", "Double"),
        ("-inf", "Double"),
        ("a bag of 3", "Bag"),
        ("M.Bag(items: [1])", "Bag"),
        ("M.Hidden(count: 1, cache: 2)", "Hidden"),
        ("M.Renamed(count: 1)", "Renamed"),
        ("M.Failable(count: 1)", "Failable"),
        // Built again, each would hold another value.
        ("M.Identified(id: 3, count: 1)", "Identified"),
        ("M.Labelled(name: \"3\", count: 1)", "Labelled"),
        ("M.Stamped(at: 2001-01-01 00:00:00 +0000)", "Stamped"),
        ("M.Namespace.Box", "Namespace.Box"),
        ("M.(unknown context at $1).Bag(items: [], mark: nil)", "Bag"),
        ("1; print(2)", "Int"),
        ("\"\\(1)\"", "String"),
    ])
    func declines(printed: String, type: String) {
        #expect(CounterexampleSource(shapes: Self.shapes).expression(for: printed, ofType: type) == nil)
    }

    // MARK: - `verify --emit-regression`

    private static let entry = SemanticIndexEntry(
        identityHash: "0xB1", templateName: "idempotence", score: 60, tier: "Likely",
        primaryFunctionName: "merge(with:)", location: "Bag.swift:1",
        firstSeenAt: "2026-12-23T00:00:00Z", lastSeenAt: "2026-12-23T00:00:00Z",
        typeName: "Bag", carrierTypeName: "Self", isInstanceMethod: true, returnsSelfType: true
    )

    /// The stdout a refuted operand stub prints, through the parser.
    private static func detail(value: String, operand: String) throws -> DefaultFailDetail {
        let stdout = """
        VERIFY_DEFAULT_RESULT: FAIL
        VERIFY_DEFAULT_TRIAL: 0
        VERIFY_DEFAULT_INPUT: shown | operand: shown
        VERIFY_DEFAULT_FORWARD: once
        VERIFY_DEFAULT_INVERSE: twice
        VERIFY_DEFAULT_VALUE_SOURCE: \(value)
        VERIFY_DEFAULT_OPERAND_SOURCE: \(operand)

        """
        let outcome = VerifyResultParser.parse(.init(exitCode: 1, stdout: stdout, stderr: ""))
        guard case let .defaultFails(detail) = outcome else {
            throw VerifyError.runnerCrashed(reason: "\(outcome)")
        }
        #expect(detail.inverseResult == "twice")
        return detail
    }

    private static func emit(_ detail: DefaultFailDetail) throws -> (contents: String?, notes: [String]) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("operand-regression-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var notes: [String] = []
        let path = SwiftInferCommand.Verify.emitRegressionTest(
            entry: entry, detail: detail, packageRoot: root, allShapes: shapes
        ) { notes.append($0) }
        #expect(FileManager.default.fileExists(atPath: root.path) == (path != nil))
        return (try path.map { try String(contentsOf: $0, encoding: .utf8) }, notes)
    }

    @Test("the law that was checked, over both values")
    func writesTheOperandLaw() throws {
        let (contents, notes) = try Self.emit(
            Self.detail(value: "M.Bag(items: [1], mark: nil)", operand: "M.Bag(items: [2], mark: nil)")
        )
        let written = try #require(contents)
        #expect(written.contains("""
            let value: Bag = Bag(items: [1], mark: nil)
            let operand: Bag = Bag(items: [2], mark: nil)
            #expect(value.merge(with: operand).merge(with: operand) == value.merge(with: operand))
        """), "\(written)")
        #expect(notes.isEmpty)
    }

    @Test("a value with no source writes no test and says so")
    func unwritableValueIsNoted() throws {
        let (contents, notes) = try Self.emit(
            Self.detail(value: "M.Bag(items: [1], mark: nil)", operand: "a bag of 3")
        )
        #expect(contents == nil)
        #expect(notes.count == 1)
        #expect(notes.first?.contains("cannot be written as Swift source: a bag of 3") == true, "\(notes)")
    }

    @Test("a refutation without the two values writes no test and says so")
    func missingValuesAreNoted() throws {
        let detail = DefaultFailDetail(trial: 0, input: "1 | operand: 2", forwardResult: "3", inverseResult: "5")
        let (contents, notes) = try Self.emit(detail)
        #expect(contents == nil)
        #expect(notes.first?.contains("did not print its two values") == true, "\(notes)")
    }

    // MARK: - `convert-counterexample --operand`

    private static func args(callee: String, operand: String?, template: String = "idempotence") ->
        ConvertCounterexampleEngine.Args {
        .init(template: template, callee: callee, type: "Bag", counterexample: "Bag(1)", operand: operand)
    }

    @Test("--operand states the two-value law, with the callee's label", arguments: [
        ("merge", "merge(operand)"), ("merge(_:)", "merge(operand)"), ("Bag.merge(with:)", "merge(with: operand)"),
    ])
    func convertWritesTheOperandLaw(callee: String, call: String) throws {
        let stub = try ConvertCounterexampleEngine.renderRegressionStub(
            args: Self.args(callee: callee, operand: "Bag(2)")
        )
        #expect(stub.contains("#expect(value.\(call).\(call) == value.\(call))"), "\(stub)")
        #expect(stub.contains("let operand: Bag = Bag(2)"))
        #expect(stub.contains("@Test func merge_isOperandIdempotent_regression_"))
    }

    @Test("without --operand the one-value law is unchanged")
    func convertWithoutOperand() throws {
        let stub = try ConvertCounterexampleEngine.renderRegressionStub(args: Self.args(callee: "tidy", operand: nil))
        #expect(stub.contains("#expect(tidy(tidy(value)) == tidy(value))"))
    }

    @Test("--operand is refused where there is no law for it")
    func convertRefusesAStrayOperand() {
        #expect(throws: (any Error).self) {
            try ConvertCounterexampleEngine.renderRegressionStub(
                args: Self.args(callee: "f", operand: "1", template: "commutativity")
            )
        }
        #expect(throws: (any Error).self) {
            try ConvertCounterexampleEngine.renderRegressionStub(args: Self.args(callee: "f(a:b:)", operand: "1"))
        }
    }

    @Test("two refutations that share a receiver are two files")
    func operandIsInTheFileName() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("operand-name-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try ["Bag(2)", "Bag(3)"].map { operand in
            try ConvertCounterexampleEngine.writeRegressionStub(
                args: Self.args(callee: "merge(with:)", operand: operand), stub: "", packageRoot: root
            ).lastPathComponent
        }
        #expect(Set(paths).count == 2)
        #expect(paths.allSatisfy { $0.hasPrefix("merge_regression_") }, "\(paths)")
    }
}
