@testable import SwiftInferTestLifter
import Testing

/// What PR 789's review found: true laws its rules hid, and two detectors they didn't reach.
@Suite("Same function and changed values, in the shapes a review found")
struct ReviewedLawTests {

    @Test("A law is still read", arguments: [
        // With no arguments the value is the receiver, so the receivers can't be alike.
        LawExample("round-trip", "reversed", "reversed", body: "#expect(x.reversed().reversed() == x)"),
        LawExample("round-trip", "reversed", "reversed", body: "XCTAssertEqual(x.reversed().reversed(), x)"),
        LawExample("round-trip", "toggled", "toggled", body: """
        let once = x.toggled()
                let twice = once.toggled()
                #expect(twice == x)
        """),
        // `$0`, `options` and `copy` are each closure's own.
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = pack(value) { $0.strict = true }
                let back = unpack(wire) { $0.strict = true }
                #expect(back == value)
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = pack(value) { options in options.strict = true }
                let back = unpack(wire) { (options: inout Options) in options.strict = true }
                #expect(back == value)
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = pack(value) { var copy = $0; copy.strict = true; return copy }
                let back = unpack(wire) { var copy = $0; copy.strict = true; return copy }
                #expect(back == value)
        """),
        // Reading `xs` backwards doesn't change it, whichever line comes first.
        LawExample("associativity", "add", body: """
        var xs = load()
                let one = xs.reduce(0, add)
                let other = xs.reversed().reduce(0, add)
                #expect(one == other)
        """),
        LawExample("associativity", "add", body: """
        var xs = load()
                let other = xs.reversed().reduce(0, add)
                let one = xs.reduce(0, add)
                #expect(one == other)
        """),
        // `.==` compares, and `size` has nothing to do with `self.pack`.
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = pack(value)
                let back = unpack(wire)
                let same = back .== value
                #expect(back == value)
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = self.pack(value)
                let back = self.unpack(wire)
                self.size = 3
                #expect(back == value)
        """),
        LawExample("monotonicity", "scale", body: """
        #expect(a < b)
                #expect(scale(a, by: 2) <= scale(b, by: 2))
        """),
        LawExample("monotonicity", "scale", body: """
        a.normalize()
                XCTAssertLessThan(a, b)
                other = 3
                XCTAssertLessThanOrEqual(scale(a), scale(b))
        """),
        LawExample("commutativity", "union", body: "#expect(a.union(b) == b.union(a))"),
        LawExample("commutativity", "union", body: "XCTAssertEqual(a.union(with: b), b.union(with: a))"),
        LawExample("commutativity", "merge", body: "#expect(store.merge(a, with: b) == store.merge(b, with: a))"),
    ])
    func stillRead(example: LawExample) {
        let found = DetectorTryTests.detections(example.body)
        #expect(found.lifted.map(\.crossValidationKey) == [example.key])
    }

    @Test("A refuted law is still read", arguments: [
        LawExample("monotonicity", "scale", body: """
        #expect(a < b)
                #expect(scale(a, by: 2) > scale(b, by: 2))
        """),
        LawExample("commutativity", "sub", body: "#expect(sub(a, from: b) != sub(b, from: a))"),
    ])
    func stillRefuted(example: LawExample) {
        let found = DetectorTryTests.detections(example.body)
        #expect(found.counterSignals.map(\.crossValidationKey) == [example.key])
    }

    @Test("Ordering two different functions says nothing about either", arguments: [
        "#expect(scale(a, by: 2) <= scale(b, by: 3))",
        "XCTAssertLessThanOrEqual(scale(a, by: 2), scale(b, by: 3))",
        "#expect(low.scale(a) <= high.scale(b))",
        "#expect(scale(a, by: 2) > scale(b, by: 3))",
        "XCTAssertGreaterThan(low.scale(a), high.scale(b))",
    ])
    func orderingOfDifferentFunctions(conclusion: String) {
        #expect(DetectorTryTests.detections("""
        #expect(a < b)
                \(conclusion)
        """) == TestLifter.Detections())
    }

    @Test("An ordering counts only while its values stay as they were", arguments: [
        "a = 9", "a += 9", "b.count -= 9", "swap(&a, &b)", "a.negate()", "if flip { b = 0 }",
    ], [
        "#expect(scale(a) <= scale(b))",
        "XCTAssertLessThanOrEqual(scale(a), scale(b))",
        "#expect(scale(a) > scale(b))",
    ])
    func orderingOfChangedValues(change: String, conclusion: String) {
        #expect(DetectorTryTests.detections("""
        var a = 1
                var b = 2
                XCTAssertLessThan(a, b)
                \(change)
                \(conclusion)
        """) == TestLifter.Detections())
    }

    @Test("Swapping operands means the same function on both sides", arguments: [
        "#expect(left.merge(a, b) == right.merge(b, a))",
        "XCTAssertEqual(left.merge(a, b), right.merge(b, a))",
        "#expect(sub(a, from: b) == sub(b, minus: a))",
        "XCTAssertEqual(sub(a, from: b), sub(b, minus: a))",
        "#expect(a.sub(from: b) == b.sub(minus: a))",
        "#expect(merge(a, b) { $0 } == merge(b, a) { $1 })",
        "#expect(left.merge(a, b) != right.merge(b, a))",
        "XCTAssertNotEqual(sub(a, from: b), sub(b, minus: a))",
        """
        let one = left.merge(a, b)
                let other = right.merge(b, a)
                #expect(one == other)
        """,
    ])
    func swapsAcrossDifferentFunctions(body: String) {
        #expect(DetectorTryTests.detections(body) == TestLifter.Detections())
    }

    @Test("A method called on a `var` counts however the `var` is declared", arguments: [
        "guard var value = load() else { return }",
        "var (value, size) = load()",
        "guard case .some(var value) = load() else { return }",
    ])
    func everyKindOfVar(declaration: String) {
        #expect(DetectorTryTests.detections("""
        \(declaration)
                let wire = pack(value)
                let back = unpack(wire)
                value.reset()
                #expect(back == value)
        """) == TestLifter.Detections())
    }

    @Test("So does one called on a loop's `var`")
    func loopVariable() {
        #expect(DetectorTryTests.detections("""
        for var value in values {
                    let wire = pack(value)
                    let back = unpack(wire)
                    value.reset()
                    #expect(back == value)
                }
        """) == TestLifter.Detections())
    }

    @Test("Assigning through `self` changes the property")
    func assignmentThroughSelf() {
        #expect(DetectorTryTests.detections("""
        let wire = pack(value)
                let back = unpack(wire)
                self.value = other
                #expect(back == value)
        """) == TestLifter.Detections())
    }
}
