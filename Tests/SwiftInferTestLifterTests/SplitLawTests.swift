@testable import SwiftInferTestLifter
import Testing

@Suite("How a law can be split over several lines")
struct SplitLawTests {

    @Test("A law written over several lines is read when `#expect` compares the results", arguments: [
        LawExample("round-trip", "encode", "decode", body: """
        let encoded = encode(value)
                let decoded = decode(encoded)
                #expect(decoded == value)
        """),
        LawExample("round-trip", "encode", "decode", body: """
        let encoded = try encode(value)
                let decoded = try decode(encoded)
                #expect(value == decoded, "lost something")
        """),
        LawExample("idempotence", "clean", body: """
        let once = clean(x)
                let twice = clean(once)
                #expect(once == twice)
        """),
        LawExample("commutativity", "merge", body: """
        let one = merge(a, b)
                let other = merge(b, a)
                #expect(one == other)
        """),
        LawExample("invariant-preservation", "sort", body: """
        let sorted = sort(xs)
                #expect(sorted.count == xs.count)
        """),
        LawExample("associativity", "add", body: """
        let forwards = xs.reduce(0, add)
                let backwards = xs.reversed().reduce(0, add)
                #expect(forwards == backwards)
        """),
    ])
    func readsExpectOverBindings(example: LawExample) {
        let found = DetectorTryTests.detections(example.body)
        #expect(found.lifted.map(\.crossValidationKey) == [example.key])
        #expect(found.counterSignals.isEmpty)
    }

    @Test("A law can be split at any point", arguments: [
        LawExample("round-trip", "encode", "decode", body: """
        let encoded = encode(value)
                #expect(decode(encoded) == value)
        """),
        LawExample("round-trip", "encode", "decode", body: """
        let decoded = try decode(encode(value))
                XCTAssertEqual(decoded, value, "lost something")
        """),
        LawExample("round-trip", "encode", "decode", body: """
        let value = load()
                let decoded = decode(encode(value))
                #expect(decoded == value)
        """),
        LawExample("round-trip", "encode", "decode", body: """
        var encoded = encode(value)
                #expect(decode(encoded) == value)
        """),
        LawExample("idempotence", "clean", body: """
        let once = clean(x)
                #expect(clean(once) == once)
        """),
        LawExample("idempotence", "pad", body: """
        let once = pad(x, to: width())
                #expect(pad(once, to: width()) == once)
        """),
        LawExample("idempotence", "clean", body: """
        let twice = clean(clean(x))
                #expect(twice == clean(x))
        """),
        LawExample("commutativity", "merge", body: """
        let one = merge(a, b)
                #expect(one == merge(b, a))
        """),
        LawExample("invariant-preservation", "sort", body: """
        let xs = load()
                let sorted = sort(xs)
                #expect(sorted.count == xs.count)
        """),
        LawExample("associativity", "add", body: """
        let reversed = xs.reversed()
                #expect(xs.reduce(0, add) == reversed.reduce(0, add))
        """),
    ])
    func readsAnySplit(example: LawExample) {
        let found = DetectorTryTests.detections(example.body)
        #expect(found.lifted.map(\.crossValidationKey) == [example.key])
        #expect(found.counterSignals.isEmpty)
    }

    @Test("Comparing two bindings states no law by itself", arguments: [
        """
        let encoded = encode(value)
                let decoded = decode(encoded)
                #expect(decoded == expected)
        """,
        """
        let encoded = encode(value)
                let decoded = decode(encoded)
                #expect(decoded != other)
        """,
        """
        let once = clean(x)
                let again = clean(x)
                #expect(once == again)
        """,
        """
        let one = merge(a, b)
                let same = merge(a, b)
                #expect(one == same)
        """,
        // `buffer` is where the bytes go, not what is read back.
        """
        let buffer = allocate(size)
                let copied = data.copyBytes(to: buffer)
                #expect(copied == size)
        """,
        "XCTAssertEqual(data.copyBytes(into: allocate(size)), size)",
        // The file was left alone. Nothing is said about making one and reading it.
        """
        let file = createTempFile(text)
                importer.importInvalid()
                #expect(String(contentsOf: file) == text)
        """,
        // `config` is no longer what `parse` returned.
        """
        var config = parse(text)
                config.disable(rule)
                #expect(config.serialized() == text)
        """,
        // `encoded` is no longer what `encode` returned.
        """
        var encoded = encode(value)
                encoded.removeLast()
                #expect(decode(encoded) == value)
        """,
        // Two functions of the state.
        """
        let loaded = step(state, .load)
                #expect(step(loaded, .noop) == loaded)
        """,
        // The closure does the work, so the law is not about `map`.
        """
        let parsed = date(name)
                #expect(parsed.map { title($0) } == name)
        """,
        // These say that `xs` has no duplicates, not that `Set` keeps the count.
        """
        let distinct = Set(xs)
                #expect(distinct.count == xs.count)
        """,
        "XCTAssertEqual(OrderedSet(xs).count, xs.count)",
    ])
    func bindingsAloneAreNoLaw(body: String) {
        #expect(DetectorTryTests.detections(body) == TestLifter.Detections())
    }
}
