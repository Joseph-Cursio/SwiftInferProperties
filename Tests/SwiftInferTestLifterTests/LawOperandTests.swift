@testable import SwiftInferTestLifter
import Testing

@Suite("What the calls in a law are given")
struct LawOperandTests {

    @Test("Applying a function twice means the same function, with the same other arguments", arguments: [
        """
        let loaded = step(start, .load)
                let after = step(loaded, .noop)
                #expect(after == loaded)
        """,
        """
        let loaded = step(start, .load)
                let after = step(loaded, .noop)
                XCTAssertEqual(after, loaded)
        """,
        """
        #expect(step(step(s, .load), .noop) == step(s, .load))
        """,
        """
        XCTAssertEqual(step(step(s, .load), .noop), step(s, .load))
        """,
        """
        #expect(step(step(s, .load), .load) == step(s, .noop))
        """,
        """
        XCTAssertEqual(step(step(s, .load), .load), step(s, .noop))
        """,
        """
        #expect(pad(pad(s, left: 2), right: 2) == pad(s, left: 2))
        """,
        """
        XCTAssertEqual(pad(pad(s, left: 2), right: 2), pad(s, left: 2))
        """,
        """
        #expect(update(update(s) { $0 + 1 }) { $0 } == update(s) { $0 + 1 })
        """,
        """
        XCTAssertEqual(update(update(s) { $0 + 1 }) { $0 }, update(s) { $0 + 1 })
        """,
        """
        #expect(strict.clean(loose.clean(x)) == loose.clean(x))
        """,
        """
        XCTAssertEqual(strict.clean(loose.clean(x)), loose.clean(x))
        """,
        """
        #expect(rotate(rotate(x, by: 90), by: -90) == x)
        """,
        """
        XCTAssertEqual(rotate(rotate(x, by: 90), by: -90), x)
        """,
        """
        #expect(step(step(s, .load), .noop) != step(s, .load))
        """,
        """
        XCTAssertNotEqual(strict.clean(loose.clean(x)), loose.clean(x))
        """,
    ])
    func differentFunctions(body: String) {
        #expect(DetectorTryTests.detections(body) == TestLifter.Detections())
    }

    @Test("A count kept by another argument isn't kept by the function", arguments: [
        """
        let few = take(xs, 10)
                #expect(few.count == xs.count)
        """,
        "XCTAssertEqual(take(xs, 10).count, xs.count)",
        "#expect(keep(xs) { _ in true }.count == xs.count)",
    ])
    func countFromAnotherArgument(body: String) {
        #expect(DetectorTryTests.detections(body) == TestLifter.Detections())
    }

    @Test("The other arguments can be there when they are the same", arguments: [
        LawExample("idempotence", "step", body: """
        let once = step(start, .load)
                let twice = step(once, .load)
                #expect(twice == once)
        """),
        LawExample("idempotence", "step", body: """
        let once = step(start, .load)
                let twice = step(once, .load)
                XCTAssertEqual(twice, once)
        """),
        LawExample("idempotence", "pad", body: """
        #expect(pad(pad(s, to: 8), to: 8) == pad(s, to:8))
        """),
        LawExample("idempotence", "pad", body: """
        XCTAssertEqual(pad(pad(s, to: 8), to: 8), pad(s, to:8))
        """),
        LawExample("idempotence", "clean", body: """
        #expect(Self.clean(clean(x)) == self.clean(x))
        """),
        LawExample("idempotence", "clean", body: """
        XCTAssertEqual(Self.clean(clean(x)), self.clean(x))
        """),
        LawExample("round-trip", "flip", "flip", body: """
        #expect(flip(flip(x, axis), axis) == x)
        """),
        LawExample("round-trip", "flip", "flip", body: """
        XCTAssertEqual(flip(flip(x, axis), axis), x)
        """),
        LawExample("round-trip", "seal", "open", body: """
        #expect(open(seal(x, with: key), using: other) == x)
        """),
        LawExample("round-trip", "seal", "open", body: """
        XCTAssertEqual(open(seal(x, with: key), using: other), x)
        """),
        LawExample("invariant-preservation", "relabel", body: """
        let marked = relabel(xs, using: nil)
                #expect(marked.count == xs.count)
        """),
    ])
    func sameFunction(example: LawExample) {
        let found = DetectorTryTests.detections(example.body)
        #expect(found.lifted.map(\.crossValidationKey) == [example.key])
    }
}
