import SwiftInferCore
@testable import SwiftInferTestLifter
import Testing

/// A property that both calls read, changed between them by one of its methods.
@Suite("Changed values: methods called on a property")
struct ChangedPropertyTests {

    /// What is read from a round trip through `codec`, with `line` between its two calls.
    private static func detections(
        _ line: String,
        property: String = "var codec = Codec()",
        codec: String = "self.codec"
    ) -> TestLifter.Detections {
        let source = """
        final class CodecTests: XCTestCase {
            \(property)
            func testRoundTrip() {
                let value = load()
                let wire = \(codec).pack(value)
                \(line)
                let back = \(codec).unpack(wire)
                XCTAssertEqual(back, value)
            }
        }
        """
        let summaries = TestSuiteParser.scan(source: source, file: "CodecTests.swift")
        var found = TestLifter.Detections()
        for summary in summaries {
            found = TestLifter.detections(
                in: Slicer.slice(summary.body),
                origin: LiftedOrigin(testMethodName: summary.methodName, sourceLocation: summary.location)
            )
        }
        return found
    }

    private static let roundTrip = [LawExample("round-trip", "pack", "unpack", body: "").key]

    @Test("A call whose result is thrown away may change it", arguments: [
        "self.codec.rules.append(r)",
        "self.codec.reset()",
        "codec.reset()",
        "try self.codec.load(rules)",
        "_ = self.codec.advance()",
        "self.codec?.rules.append(r)",
        "if strict { self.codec.reset() }",
        "rules.forEach { self.codec.register($0) }",
        "rules.forEach { rule in log(rule); self.codec.register(rule) }",
        "let last = self.codec.rules.removeLast()",
    ])
    func changed(line: String) {
        #expect(Self.detections(line) == TestLifter.Detections())
        // The type may not say what `codec` is: it can be inherited, or be declared beside an extension.
        #expect(Self.detections(line, property: "") == TestLifter.Detections())
        #expect(Self.detections(line, codec: "codec") == TestLifter.Detections())
    }

    @Test("A method that always changes its value does so in a class held by a `let`")
    func changedThroughLet() {
        let line = "self.codec.rules.append(r)"
        #expect(Self.detections(line, property: "let codec = Codec()") == TestLifter.Detections())
        #expect(Self.detections("codec.rules.append(r)", property: "", codec: "codec") == TestLifter.Detections())
        #expect(DetectorTryTests.detections("""
        let codec = Codec()
                let once = codec.clean(x)
                codec.rules.append(r)
                let twice = codec.clean(once)
                #expect(once == twice)
        """) == TestLifter.Detections())
    }

    @Test("Any other call changes nothing", arguments: [
        "let other = self.codec.pack(second)",
        "XCTAssertTrue(self.codec.isValid(wire))",
        "let all = others.map { self.codec.pack($0) }",
        "self.logger.log(wire)",
        "self.wait(for: [ready])",
        "self.measure { run() }",
        "Codec.register(rule)",
        "others.forEach { codec in codec.reset() }",
        "defer { self.codec.reset() }",
        "addTeardownBlock { self.codec.reset() }",
        "addTeardownBlock { self.codec.rules.removeAll() }",
    ])
    func unchanged(line: String) {
        #expect(Self.detections(line).lifted.map(\.crossValidationKey) == Self.roundTrip)
    }

    @Test("A property that can't be set keeps its value", arguments: [
        "let codec = Codec()",
        "static let codec = Codec()",
        "var codec: Codec { Codec() }",
        "var codec: Codec { get { Codec() } }",
    ])
    func fixed(property: String) {
        for line in ["self.codec.check(wire)", "codec.check(wire)"] {
            #expect(Self.detections(line, property: property).lifted.map(\.crossValidationKey) == Self.roundTrip)
        }
    }

    @Test("One that can be set doesn't", arguments: [
        "var codec: Codec!",
        "lazy var codec = Codec()",
        "var codec = Codec() { didSet { log(codec) } }",
        "var codec: Codec { get { store.codec } set { store.codec = newValue } }",
        "let other = Codec()",
    ])
    func settable(property: String) {
        #expect(Self.detections("self.codec.reset()", property: property) == TestLifter.Detections())
    }

    @Test("A change before both calls is part of building the codec")
    func changedFirst() {
        let found = DetectorTryTests.detections("""
        self.codec.rules.append(r)
                let value = load()
                let wire = self.codec.pack(value)
                let back = self.codec.unpack(wire)
                #expect(back == value)
        """)
        #expect(found.lifted.map(\.crossValidationKey) == Self.roundTrip)
    }
}
