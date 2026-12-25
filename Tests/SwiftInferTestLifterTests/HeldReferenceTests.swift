import Foundation
import SwiftInferCore
@testable import SwiftInferTestLifter
import Testing

/// A `let` that holds a class, changed between two calls by one of the class's own methods.
@Suite("Changed values: a class held by a `let`")
struct HeldReferenceTests {

    /// The laws `discover` reads off a round trip through `codec`, with `line` between its two calls.
    private static func laws(
        _ line: String = "codec.reset()",
        property: String = "",
        local: String = "",
        codec: String = "codec",
        source: String = "public final class Codec { func reset() {} }",
        parameters: String = ""
    ) throws -> [CrossValidationKey] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HeldReference-\(UUID())")
        let sources = root.appendingPathComponent("Sources")
        let tests = root.appendingPathComponent("Tests")
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in [sources, tests] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try source.write(to: sources.appendingPathComponent("Codec.swift"), atomically: true, encoding: .utf8)
        try """
        struct CodecTests {
            \(property)
            @Test func roundTrip(\(parameters)) {
                \(local)
                let value = load()
                let wire = \(codec).pack(value)
                \(line)
                let back = \(codec).unpack(wire)
                #expect(back == value)
            }
        }
        """.write(to: tests.appendingPathComponent("CodecTests.swift"), atomically: true, encoding: .utf8)
        return try TestLifter.discover(in: [tests], sourceDirectories: [sources])
            .liftedSuggestions
            .map(\.crossValidationKey)
    }

    private static let roundTrip = [LawExample("round-trip", "pack", "unpack", body: "").key]

    private static let bindings = [
        "let codec = Codec()",
        "let codec = Codec(rules: rules)",
        "let codec: Codec = make()",
        "let codec: any Coding = Codec()",
        "let codec = try Codec.init()",
        "let codec = Kit.Codec()",
        "let codec = Codec<Int>()",
        "let codec = Codec.shared",
    ]

    @Test("Its own method may change it, in a local or a property", arguments: bindings)
    func changed(binding: String) throws {
        #expect(try Self.laws(local: binding).isEmpty)
        #expect(try Self.laws(property: binding).isEmpty)
        #expect(try Self.laws("self.codec.reset()", property: binding, codec: "self.codec").isEmpty)
    }

    @Test("So may a call from another scope, or on a parameter")
    func changedElsewhere() throws {
        let local = "let codec = Codec()"
        #expect(try Self.laws("if strict { codec.reset() }", local: local).isEmpty)
        #expect(try Self.laws("rules.forEach { codec.register($0) }", local: local).isEmpty)
        #expect(try Self.laws("await codec.reset()", local: local, source: "actor Codec {}").isEmpty)
        #expect(try Self.laws(parameters: "codec: Codec").isEmpty)
        #expect(try Self.laws(property: "var codec: Codec { shared }").isEmpty)
    }

    @Test("A struct can't change in a `let`, and an unknown type isn't assumed to", arguments: [
        "public struct Codec {}",
        "enum Codec {}",
        "// The class that Codec replaced.\nstruct Codec {}",
        "// See class Codec.\nstruct Codec {}",
        "final class Codecs { class func codec() {} }",
        "",
    ])
    func unchanged(source: String) throws {
        #expect(try Self.laws(local: "let codec = Codec()", source: source) == Self.roundTrip)
        #expect(try Self.laws(property: "let codec = Codec()", source: source) == Self.roundTrip)
    }

    @Test("A call that changes nothing the law reads leaves it", arguments: [
        "let other = codec.pack(second)",
        "#expect(codec.isValid(wire))",
        "let all = others.map { codec.pack($0) }",
        "let spare = Codec(); spare.reset()",
        "do { let codec = Codec(); codec.reset() }",
        "defer { codec.reset() }",
    ])
    func otherCalls(line: String) throws {
        #expect(try Self.laws(line, local: "let codec = Codec()") == Self.roundTrip)
    }

    @Test("The nearest declaration says what a name holds")
    func nearest() throws {
        #expect(try Self.laws(property: "let codec = Codec()", local: "let codec = makeCodec()") == Self.roundTrip)
        #expect(try Self.laws(property: "let codec = makeCodec()", local: "let codec = Codec()").isEmpty)
    }

    @Test("A class that the tests declare counts too")
    func declaredInTests() throws {
        #expect(try Self.laws(
            property: "final class Stub { func reset() {} }",
            local: "let codec = Stub()",
            source: ""
        ).isEmpty)
    }
}
