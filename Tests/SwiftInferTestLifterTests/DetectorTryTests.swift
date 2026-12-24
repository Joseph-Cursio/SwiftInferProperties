import SwiftInferCore
@testable import SwiftInferTestLifter
import Testing

/// One test body and the law it states or refutes.
struct LawExample: CustomTestStringConvertible, Sendable {
    let law: String
    let callees: [String]
    let body: String

    init(_ law: String, _ callees: String..., body: String) {
        self.law = law
        self.callees = callees
        self.body = body
    }

    var testDescription: String { "\(law): \(body)" }
    var key: CrossValidationKey { CrossValidationKey(templateName: law, calleeNames: callees) }
}

/// Every detector matches calls, and a `try` hides the call after it. `RoundTripTryTests` covers round
/// trips; these cover the other laws, stated and refuted.
@Suite("The other laws with `try` in them")
struct DetectorTryTests {

    static let stated = [
        LawExample("idempotence", "clean", body: "XCTAssertEqual(try clean(clean(x)), try clean(x))"),
        LawExample("idempotence", "clean", body: "#expect(try clean(try clean(x)) == clean(x))"),
        LawExample("idempotence", "clean", body: """
        let once = try clean(x)
                let twice = try clean(once)
                XCTAssertEqual(once, twice)
        """),
        LawExample("commutativity", "merge", body: "XCTAssertEqual(try merge(a, b), try merge(b, a))"),
        LawExample("commutativity", "merge", body: "#expect(try? merge(a, b) == merge(b, a))"),
        LawExample("commutativity", "merge", body: "#expect(try! a.merge(b) == b.merge(a))"),
        LawExample("commutativity", "merge", body: """
        let one = try merge(a, b)
                let other = try merge(b, a)
                XCTAssertEqual(one, other)
        """),
        LawExample("monotonicity", "score", body: """
        XCTAssertLessThan(a, b)
                XCTAssertLessThanOrEqual(try score(a), try score(b))
        """),
        LawExample("monotonicity", "score", body: """
        #expect(a < b)
                #expect(try score(a) <= score(b))
        """),
        LawExample("invariant-preservation", "sort", body: "XCTAssertEqual(try sort(xs).count, xs.count)"),
        LawExample("invariant-preservation", "sort", body: """
        let sorted = try sort(xs)
                XCTAssertEqual(sorted.count, xs.count)
        """),
        LawExample("associativity", "add", body: """
        XCTAssertEqual(try xs.reduce(0, add), try xs.reversed().reduce(0, add))
        """),
        LawExample("differential-equivalence", "parse", "oracle", body: "#expect(try parse(text) == oracle(text))"),
        LawExample("differential-equivalence", "parse", "oracle", body: "try #require(parse(text) == oracle(text))"),
        LawExample("commutativity", "merge", body: "try XCTAssertEqual(merge(a, b), merge(b, a))"),
        LawExample("differential-equivalence", "parse", "oracle", body: """
        let mine = try parse(text)
                XCTAssertEqual(mine, try oracle(text))
        """),
    ]

    @Test("A stated law is read", arguments: stated)
    func readsStatedLaw(example: LawExample) {
        let found = Self.detections(example.body)
        #expect(found.lifted.map(\.crossValidationKey) == [example.key])
        #expect(found.counterSignals.isEmpty)
    }

    static let refuted = [
        LawExample("idempotence", "clean", body: "XCTAssertNotEqual(try clean(clean(x)), try clean(x))"),
        LawExample("idempotence", "clean", body: """
        let once = try clean(x)
                let twice = try clean(once)
                #expect(once != twice)
        """),
        LawExample("commutativity", "merge", body: "#expect(try merge(a, b) != merge(b, a))"),
        LawExample("monotonicity", "score", body: """
        #expect(a < b)
                #expect(try score(a) > score(b))
        """),
        LawExample("invariant-preservation", "sort", body: "XCTAssertNotEqual(try sort(xs).count, xs.count)"),
        LawExample("associativity", "add", body: "#expect(try xs.reduce(0, add) != xs.reversed().reduce(0, add))"),
    ]

    @Test("A refuted law is read", arguments: refuted)
    func readsRefutedLaw(example: LawExample) {
        let found = Self.detections(example.body)
        #expect(found.counterSignals.map(\.crossValidationKey) == [example.key])
        #expect(found.lifted.isEmpty)
    }

    @Test("A refutation is still read when its input comes from a throwing call", arguments: [
        LawExample("idempotence", "clean", body: """
        let x = try load()
                #expect(clean(clean(x)) != clean(x))
        """),
        LawExample("commutativity", "merge", body: """
        let a = try load()
                let b = try load()
                #expect(merge(a, b) != merge(b, a))
        """),
    ])
    func inputFromThrowingCall(example: LawExample) {
        #expect(Self.detections(example.body).counterSignals.map(\.crossValidationKey) == [example.key])
    }

    @Test("`await` still hides a call", arguments: [
        "XCTAssertEqual(try await clean(clean(x)), try await clean(x))",
        "#expect(try await merge(a, b) == merge(b, a))",
        "#expect(try await merge(a, b) != merge(b, a))",
    ])
    func awaitIsNotRead(body: String) {
        #expect(Self.detections(body) == TestLifter.Detections())
    }

    private static func detections(_ body: String) -> TestLifter.Detections {
        let slice = SlicerTestHelper.sliceFirstBody(in: """
        import XCTest
        final class T: XCTestCase {
            func testLaw() async throws {
                \(body)
            }
        }
        """)
        return TestLifter.detections(in: slice, origin: LiftedOrigin(
            testMethodName: "testLaw",
            sourceLocation: SourceLocation(file: "T.swift", line: 1, column: 1)
        ))
    }
}
