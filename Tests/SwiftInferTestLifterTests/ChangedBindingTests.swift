@testable import SwiftInferTestLifter
import Testing

@Suite("Bindings that change before the assertion")
struct ChangedBindingTests {

    @Test("A law isn't read off a value that was changed since", arguments: changed)
    func changedValues(body: String) {
        #expect(DetectorTryTests.detections(body) == TestLifter.Detections())
    }

    @Test("A `var` is read like a `let` when nothing changes it", arguments: [
        LawExample("round-trip", "pack", "unpack", body: """
        var wire = pack(value)
                var back = unpack(wire)
                #expect(back == value)
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        var wire = pack(value)
                var back = unpack(wire)
                XCTAssertEqual(back, value)
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = pack(value)
                var back = unpack(wire)
                #expect(back == value)
                back.stamp = 0
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = pack(value)
                var back = unpack(wire)
                XCTAssertEqual(back, value)
                back.stamp = 0
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        var value = Doc()
                value.stamp = 3
                value.normalize()
                let wire = pack(value)
                let back = unpack(wire)
                #expect(back == value)
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        var value = Doc()
                value.stamp = 3
                value.normalize()
                let wire = pack(value)
                let back = unpack(wire)
                XCTAssertEqual(back, value)
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = pack(value)
                let back = unpack(wire)
                other.stamp = 0
                log(back)
                count += back.count
                #expect(back == value)
        """),
        LawExample("round-trip", "pack", "unpack", body: """
        let wire = pack(value)
                let back = unpack(wire)
                other.stamp = 0
                log(back)
                count += back.count
                XCTAssertEqual(back, value)
        """),
        LawExample("round-trip", "pack", "unpacked", body: """
        var wire = pack(value)
                let back = wire.unpacked()
                #expect(back == value)
        """),
        LawExample("round-trip", "pack", "unpacked", body: """
        var wire = pack(value)
                let back = wire.unpacked()
                XCTAssertEqual(back, value)
        """),
        LawExample("round-trip", "encode", "decode", body: """
        let encoder = Coder()
                encoder.strict = true
                let data = encoder.encode(value)
                let back = decoder.decode(data)
                #expect(back == value)
        """),
        LawExample("round-trip", "encode", "decode", body: """
        let encoder = Coder()
                encoder.strict = true
                let data = encoder.encode(value)
                let back = decoder.decode(data)
                XCTAssertEqual(back, value)
        """),
        LawExample("idempotence", "clean", body: """
        var once = clean(x)
                var twice = clean(once)
                #expect(once == twice)
        """),
        LawExample("idempotence", "clean", body: """
        var once = clean(x)
                var twice = clean(once)
                XCTAssertEqual(once, twice)
        """),
    ])
    func unchangedValues(example: LawExample) {
        let found = DetectorTryTests.detections(example.body)
        #expect(found.lifted.map(\.crossValidationKey) == [example.key])
    }

    private static let changed = changesToRoundTrip.flatMap { change in
        ["#expect(back == value)", "XCTAssertEqual(back, value)"].map { assertion in
            """
            var value = Doc()
                    var wire = pack(value)
                    var back = unpack(wire)
                    \(change)
                    \(assertion)
            """
        }
    } + [
        """
        let model = pack(value)
                let back = unpack(model)
                model.stamp = 0
                #expect(back == value)
        """,
        """
        let model = pack(value)
                let back = unpack(model)
                model.stamp = 0
                XCTAssertEqual(back, value)
        """,
        """
        let once = clean(x)
                var twice = clean(once)
                twice.removeLast()
                #expect(twice == once)
        """,
        """
        let once = clean(x)
                var twice = clean(once)
                twice.removeLast()
                XCTAssertEqual(twice, once)
        """,
        """
        var one = merge(a, b)
                let other = merge(b, a)
                one.sort()
                #expect(one == other)
        """,
        """
        var one = merge(a, b)
                let other = merge(b, a)
                one.sort()
                XCTAssertEqual(one, other)
        """,
        """
        var sorted = sort(xs)
                sorted.append(last)
                #expect(sorted.count == xs.count)
        """,
        """
        var sorted = sort(xs)
                sorted.append(last)
                XCTAssertEqual(sorted.count, xs.count)
        """,
        """
        var one = xs.reduce(0, add)
                let other = xs.reversed().reduce(0, add)
                one += 1
                #expect(one == other)
        """,
        """
        var one = xs.reduce(0, add)
                let other = xs.reversed().reduce(0, add)
                one += 1
                XCTAssertEqual(one, other)
        """,
        """
        var mine = mySort(input)
                mine.append(1)
                #expect(mine == input.sorted())
        """,
        """
        var mine = mySort(input)
                mine.append(1)
                XCTAssertEqual(mine, input.sorted())
        """,
        """
        var twice = clean(clean(x))
                twice.append(1)
                #expect(twice != clean(x))
        """,
    ]

    /// To the result, to what it was made from, and to the input.
    private static let changesToRoundTrip = [
        "back.stamp = value.stamp",
        "back = other",
        "back.items[0] = 1",
        "back[0] = 1",
        "back.count += 1",
        "fix(&back)",
        "fix(&back.items)",
        "back.normalize()",
        "back.items.append(1)",
        "back?.stamp = 0",
        "(back, rest) = split()",
        "if flag { back.stamp = 0 }",
        "repair { back.stamp = 0 }",
        "wire.append(0)",
        "let first = wire.removeFirst()",
        "wire = other",
        "value.stamp = 0",
        "value.reset()",
    ]
}
