import SwiftInferCore
@testable import SwiftInferTestLifter
import Testing

/// A value changed between two calls by a function that the test calls: a helper method of the test
/// case, or a function inside the test.
@Suite("Changed values: helpers that the test calls")
struct ChangingHelperTests {

    /// What is read from a round trip through `codec`, with `line` between its two calls and `members`
    /// beside the test.
    private static func laws(
        _ line: String = "self.resetCodec()",
        members: String = "",
        local: String = "",
        codec: String = "self.codec",
        file: String = ""
    ) -> [CrossValidationKey] {
        let source = """
        final class CodecTests: XCTestCase {
            var codec = Codec()
            var log: [String] = []
            \(members)
            func testRoundTrip() {
                \(local)
                let value = load()
                let wire = \(codec).pack(value)
                \(line)
                let back = \(codec).unpack(wire)
                XCTAssertEqual(back, value)
            }
        }
        \(file)
        """
        return TestSuiteParser.scan(source: source, file: "CodecTests.swift").flatMap { summary in
            let origin = LiftedOrigin(testMethodName: summary.methodName, sourceLocation: summary.location)
            let found = TestLifter.detections(in: Slicer.slice(summary.body), origin: origin)
            return found.lifted.map(\.crossValidationKey)
        }
    }

    private static let roundTrip = [LawExample("round-trip", "pack", "unpack", body: "").key]

    @Test("A helper that changes the property changes what is read", arguments: [
        "func resetCodec() { codec = Codec() }",
        "func resetCodec() { self.codec = Codec() }",
        "func resetCodec() { codec.reset() }",
        "func resetCodec() { self.codec.rules.append(rule) }",
        "func resetCodec() { rules.forEach { codec.register($0) } }",
        "func resetCodec() { if strict { codec.reset() } }",
        "func resetCodec() { defer { codec.reset() }; log.append(name) }",
        "func resetCodec() { strengthen(&codec) }",
        // Through another helper, and one that calls itself.
        "func resetCodec() { clear() }\n    func clear() { codec.reset() }",
        "func resetCodec() { if again { resetCodec() }; codec.reset() }",
        // Which of two overloads is called isn't known.
        "func resetCodec() {}\n    func resetCodec(to other: Codec) { codec = other }",
    ])
    func changed(members: String) {
        #expect(Self.laws(members: members).isEmpty)
        #expect(Self.laws("resetCodec()", members: members, codec: "codec").isEmpty)
        #expect(Self.laws("let old = resetCodec()", members: members).isEmpty)
        #expect(Self.laws("if strict { try await resetCodec() }", members: members).isEmpty)
    }

    @Test("A helper can be static, or stand in an extension")
    func elsewhere() {
        #expect(Self.laws(
            "Self.resetCodec()",
            members: "static var shared = Codec()\n    static func resetCodec() { shared.reset() }",
            codec: "Self.shared"
        ).isEmpty)
        let helper = "func resetCodec() { codec.reset() }"
        #expect(Self.laws(file: "extension CodecTests { \(helper) }").isEmpty)
        #expect(Self.laws(file: "extension OtherTests { \(helper) }") == Self.roundTrip)
    }

    @Test("A function inside the test changes the test's own values")
    func localFunction() {
        let local = "var codec = Codec()\n        func resetCodec() { codec.reset() }"
        #expect(Self.laws("resetCodec()", local: local, codec: "codec").isEmpty)
        // The test's own `codec` is not the property, which is what a method changes.
        #expect(Self.laws(
            members: "func resetCodec() { codec.reset() }",
            local: "let codec = Codec()",
            codec: "codec"
        ) == Self.roundTrip)
    }

    @Test("A helper that leaves the property alone changes nothing", arguments: [
        "func resetCodec() { log.append(name) }",
        "func resetCodec() -> Wire { codec.pack(second) }",
        "func resetCodec() -> Wire { if strict { codec.pack(second) } else { codec.pack(third) } }",
        "func resetCodec() -> Wire { let wire = codec.pack(second); return wire }",
        "func resetCodec() { var codec = Codec(); codec.reset() }",
        "func resetCodec(_ codec: inout Codec) { codec.reset() }",
        "func resetCodec() { addTeardownBlock { self.codec.reset() } }",
        "func resetOther() { codec.reset() }",
        "struct Other { func resetCodec() { codec.reset() } }",
        "",
    ])
    func unchanged(members: String) {
        #expect(Self.laws(members: members) == Self.roundTrip)
        #expect(Self.laws("let other = resetCodec()", members: members, codec: "codec") == Self.roundTrip)
    }

    @Test("Another object's method of the same name is not the helper")
    func anotherReceiver() {
        #expect(Self.laws(
            "other.resetCodec()",
            members: "func resetCodec() { codec.reset() }"
        ) == Self.roundTrip)
    }

    @Test("A result that a branch gives back is used")
    func branchValue() {
        let line = "let other = if strict { self.codec.pack(second) } else { self.codec.pack(third) }"
        #expect(Self.laws(line) == Self.roundTrip)
    }

    @Test("Helpers that all call each other are each read once", .timeLimit(.minutes(1)))
    func manyPaths() {
        let names = (0 ..< 24).map { "step\($0)" }
        let calls = names.map { "\($0)()" }.joined(separator: "; ")
        let steps = names.map { "func \($0)() { \(calls) }" }.joined(separator: "\n    ")
        let clean = "\(steps)\n    func resetCodec() { \(calls) }"
        #expect(Self.laws(members: clean) == Self.roundTrip)
        #expect(Self.laws(members: "\(clean)\n    func step0(to other: Codec) { codec = other }").isEmpty)
        // What was found for one call serves the next.
        #expect(Self.laws("step3()\n        resetCodec()", members: clean) == Self.roundTrip)
    }

    @Test("A helper called before both calls, or after the test, doesn't matter")
    func otherTimes() {
        let members = "func resetCodec() { codec.reset() }"
        #expect(Self.laws("", members: members, local: "resetCodec()") == Self.roundTrip)
        #expect(Self.laws("defer { resetCodec() }", members: members) == Self.roundTrip)
    }
}
