@testable import SwiftInferTestLifter
import Testing

/// Which value a name stands for: the test's own, a property of the test case, or another scope's.
@Suite("Changed values: `self` and scopes")
struct NameScopeTests {

    @Test("A property that a call reads can change it", arguments: [
        """
        let once = self.codec.clean(x)
                self.codec = strict
                let twice = self.codec.clean(once)
                #expect(once == twice)
        """,
        """
        let once = clean(x, self.mode)
                self.mode = .strict
                let twice = clean(once, self.mode)
                XCTAssertEqual(once, twice)
        """,
        """
        let once = self.codec.clean(x)
                self.codec.rules[0] = strict
                let twice = self.codec.clean(once)
                #expect(once != twice)
        """,
        """
        let one = self.store.merge(a, b)
                self.store = other
                let two = self.store.merge(b, a)
                #expect(one == two)
        """,
        """
        let once = codec.clean(x)
                self.codec = strict
                let twice = codec.clean(once)
                #expect(once == twice)
        """,
        """
        let once = self.codec.clean(x)
                codec = strict
                let twice = self.codec.clean(once)
                #expect(once == twice)
        """,
        // `self` as a whole, on either side.
        """
        let wire = pack(value, for: self)
                self.mode = .strict
                let back = unpack(wire, for: self)
                #expect(back == value)
        """,
        """
        let once = self.codec.clean(x)
                self = other
                let twice = self.codec.clean(once)
                #expect(once == twice)
        """,
    ])
    func changedProperty(body: String) {
        #expect(DetectorTryTests.detections(body) == TestLifter.Detections())
    }

    @Test("Another variable of the same name changes nothing", arguments: [
        "self.back = back",
        "self.back.normalize()",
        "Self.last = 3",
        "do { var back = other; back.normalize() }",
        "do { var back = other; back.stamp = 0 }",
        "if var back = other { back.stamp = 0 }",
        "if ready { guard var back = other else { return }; back.stamp = 0 }",
        "for var back in others { back.stamp = 0 }",
        "while var back = next() { back.stamp = 0 }",
        "switch other { case .some(var back): back.stamp = 0; default: break }",
        "others.forEach { if var back = $0 { back.stamp = 0 } }",
        "others.forEach { item in guard var back = item else { return }; back.stamp = 0 }",
        "others.forEach { item in var (back, rest) = item; back.stamp = 0; rest.stamp = 0 }",
        "func reset(_ back: inout Doc) { back.stamp = 0 }",
    ])
    func sameNameElsewhere(line: String) {
        let found = DetectorTryTests.detections("""
        let value = load()
                let wire = Self.pack(value)
                let back = Self.unpack(wire)
                \(line)
                #expect(back == value)
        """)
        #expect(found.lifted.map(\.crossValidationKey) == [
            LawExample("round-trip", "pack", "unpack", body: "").key
        ])
    }

    @Test("The test's own variable does, from inside another scope too", arguments: [
        "do { back.stamp = 0 }",
        "if ready { back.normalize() }",
        "if let back = other { log(back) } else { back.stamp = 0 }",
        "do { var back = other; back.stamp = 0 }; back.stamp = 0",
        "others.forEach { item in back.stamp = item.stamp }",
        "others.forEach { other in self.back = other; back.normalize() }",
        "do { let other = 3 }; back.normalize()",
        "switch other { case .some(var other): back.stamp = other.stamp; default: break }",
    ])
    func changedFromAnotherScope(line: String) {
        #expect(DetectorTryTests.detections("""
        let value = load()
                let wire = pack(value)
                var back = unpack(wire)
                \(line)
                #expect(back == value)
        """) == TestLifter.Detections())
    }

    @Test("What an assertion's comment says is no part of the ordering")
    func commentOnPrecondition() {
        let found = DetectorTryTests.detections("""
        var index = 0
                #expect(a < b, "case \\(index)")
                index += 1
                #expect(scale(a) <= scale(b))
        """)
        #expect(found.lifted.map(\.crossValidationKey) == [LawExample("monotonicity", "scale", body: "").key])
    }
}
