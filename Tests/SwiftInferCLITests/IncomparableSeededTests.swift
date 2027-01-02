import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// With `--seeds`, a function that no other law speaks to gets a law of its own, which can need the same `==` as the
/// law that was left out: `f(x) == f(x)`, or the two laws of a mutator.
@Suite("A seed doesn't bring back a law whose results can't be compared")
struct IncomparableSeededTests {

    private typealias Seed = SeedManifest.Seed

    private static func seed(_ symbol: String, line: Int = 2, kind: SeedKind = .pureFunction) -> Seed {
        Seed(file: "Source.swift", line: line, symbol: symbol, kind: kind)
    }

    private struct Result {
        let laws: [String]
        let output: String
        let notes: [String]
    }

    private static func run(_ source: String, seeds: [Seed] = [seed("normalize")]) throws -> Result {
        let root = try writeDPFixture(name: "IncomparableSeeded", contents: source)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = DPRecordingOutput()
        let diagnostics = DPRecordingDiagnosticOutput()
        try SwiftInferCommand.Discover.run(
            directory: root, output: output, includePossible: .enabled,
            seedManifest: SeedManifest(seeds: seeds), diagnostics: diagnostics
        )
        let templates = output.text.split(separator: "\n").filter { $0.hasPrefix("Template: ") }
        return Result(
            laws: templates.map { String($0.dropFirst("Template: ".count)) }.sorted(), output: output.text,
            notes: diagnostics.lines.filter { $0.hasPrefix("note: seeded function") }
        )
    }

    private static let box = "struct Box { var n = 0 }\n"
    private static let missing = " law is synthesized, because it needs a `==` for Box, which no scanned declaration "
        + "makes Equatable"

    @Test("the function gets no law, and a note says why", arguments: ["", "private "])
    func withheld(access: String) throws {
        let source = Self.box + access + "func normalize(_ box: Box) -> Box { box }"
        let without = try Self.run(source)
        #expect(without.laws.isEmpty, "\(without)")
        #expect(without.notes.count == 1 && without.notes[0].hasSuffix("no determinism" + Self.missing), "\(without)")
        let with = try Self.run(source + "\nextension Box: Equatable {}")
        #expect(with.laws.contains("idempotence"), "\(with)")
    }

    /// The linter names the types that only have to be declared `Equatable`, and the law says so.
    @Test("unless the seed says what to declare first")
    func remedied() throws {
        let requirement = SeedRequirement(equatable: ["Box"])
        let result = try Self.run(Self.pair(), seeds: [
            Seed(file: "Source.swift", line: 3, symbol: "add", kind: .pureMutator, requires: requirement),
            Seed(file: "Source.swift", line: 4, symbol: "adding", requires: requirement),
        ])
        #expect(result.laws == ["determinism", "mutator-determinism", "mutator-idempotence"], "\(result)")
        #expect(result.output.contains("Declare `Equatable` on `Box` first"), "\(result)")
        #expect(result.notes.isEmpty, "\(result)")
    }

    /// No law was left out here, so the seed's own law stays as it was. Accepting it says what is missing.
    @Test("nor does it take away the law of a function that had no other")
    func otherFunctions() throws {
        let result = try Self.run(
            Self.box + "func load(_ count: Int) -> Box { Box(n: count) }\nfunc fill(_ box: inout Box) { box.n = 1 }",
            seeds: [Self.seed("load"), Self.seed("fill", line: 3, kind: .pureMutator)]
        )
        #expect(result.laws == ["determinism", "mutator-determinism", "mutator-idempotence"], "\(result)")
    }

    private static func pair(adding: String = "Box", add: String = "Void") -> String {
        box + """
            extension Box {
                mutating func add(_ count: Int) -> \(add) { n += count; \(add == "Int" ? "return n" : "") }
                func adding(_ count: Int) -> \(adding) { Box(n: n + count) }
            }
            """
    }

    @Test("neither half of a pair gets one", arguments: ["Box", "Self"])
    func bothHalves(result: String) throws {
        let seeds = [Self.seed("add", line: 3, kind: .pureMutator), Self.seed("adding", line: 4)]
        let without = try Self.run(Self.pair(adding: result), seeds: seeds)
        #expect(without.laws.isEmpty, "\(without)")
        #expect(without.notes.count == 2, "\(without)")
        #expect(without.notes.contains { $0.contains("`adding`") && $0.hasSuffix("no determinism" + Self.missing) })
        #expect(without.notes.contains { $0.contains("`add`") && $0.hasSuffix("no mutator" + Self.missing) })
        let with = try Self.run(Self.pair(adding: result) + "\nextension Box: Equatable {}", seeds: seeds)
        #expect(with.laws == ["dual-style-consistency"] && with.notes.isEmpty, "\(with)")
    }

    /// `add` gives back a number here, and `f(x) == f(x)` compares those.
    @Test("a half whose own law compares something else keeps it")
    func otherValue() throws {
        let seeds = [Self.seed("add", line: 3), Self.seed("adding", line: 4)]
        let result = try Self.run(Self.pair(add: "Int"), seeds: seeds)
        #expect(result.laws == ["determinism"] && result.output.contains("add(_:)"), "\(result)")
        #expect(result.notes.count == 1 && result.notes[0].contains("`adding`"), "\(result)")
    }

    @Test("nor does a mutating method whose idempotence was left out")
    func mutator() throws {
        let source = Self.box + "extension Box { mutating func normalize() { n = 0 } }"
        let result = try Self.run(source, seeds: [Self.seed("normalize", kind: .pureMutator)])
        #expect(result.laws.isEmpty && result.notes.count == 1, "\(result)")
        #expect(result.notes.first?.hasSuffix("no mutator" + Self.missing) == true, "\(result)")
    }

    /// Another veto took the idempotence law first. The seed's own law isn't ruled out by that one.
    @Test("a function that waits gets none either", arguments: ["async", "async throws"])
    func asynchronous(effects: String) throws {
        let function = "@ClockDeterministic func normalize(_ box: Box) \(effects) -> Box { box }"
        let without = try Self.run(Self.box + function)
        #expect(without.laws.isEmpty && without.notes.count == 1, "\(without)")
        #expect(without.notes.first?.hasSuffix("no determinism" + Self.missing) == true, "\(without)")
        let with = try Self.run(Self.box + function + "\nextension Box: Equatable {}")
        #expect(with.laws.count == 1 && with.notes.isEmpty, "\(with)")
    }

    @Test("one that is impure too gets the note about that, and no other")
    func impure() throws {
        let result = try Self.run(Self.box + "func normalize(_ box: Box) -> Box { print(box.n); return box }")
        #expect(result.laws.isEmpty && result.notes.count == 1, "\(result)")
        #expect(result.notes.first?.contains("is judged impure") == true, "\(result)")
    }
}
