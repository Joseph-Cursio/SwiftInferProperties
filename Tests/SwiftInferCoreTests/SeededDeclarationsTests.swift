@testable import SwiftInferCore
import Testing

/// Which declaration a seed names, over scanned source: the line ranges are the point, so none of
/// these builds a summary by hand.
@Suite("SeededDeclarations — a seed names a declaration, not a name")
struct SeededDeclarationsTests {

    private static let source = """
    enum Parser {
        static func parse(_ text: String) -> Int { text.count }

        /// Documented, and above the attribute the linter reports.
        @available(macOS 13, *)
        @inlinable
        static func parse(_ bytes: [UInt8]) -> Int {
            let first = bytes.first ?? 0
            return Int(first)
        }

        static func parse(_ value: Double) -> Int { Int(value) }
    }
    """

    private struct Outcome {
        let named: [String]
        let possible: [String]
        let unnamed: [String]
    }

    private static func outcome(
        seededAt lines: Int...,
        file: String = "Sources/Parser.swift",
        kind: SeedKind = .pureFunction,
        effect: SeedEffect? = nil,
        source: String = source,
        rank: (FunctionSummary) -> Int? = { _ in 0 }
    ) -> Outcome {
        let summaries = FunctionScanner.scan(source: source, file: "/abs/Sources/Parser.swift")
        let seeded = SeededDeclarations(
            seeds: lines.map { SeedManifest.Seed(file: file, line: $0, symbol: "parse", kind: kind, effect: effect) },
            among: summaries,
            rank: rank
        )
        let type = { (summary: FunctionSummary) in summary.parameters.first?.typeText ?? "?" }
        return Outcome(
            named: summaries.filter(seeded.names).map(type),
            possible: summaries.filter(seeded.mayName).map(type),
            unnamed: seeded.unnamed.map(type)
        )
    }

    @Test("a seed names the declaration whose lines hold it", arguments: [
        (2, "String"),
        (5, "[UInt8]"), // The first attribute: what the linter reports for a purity seed.
        (7, "[UInt8]"), // The `func` keyword: the scan's own location.
        (12, "Double"),
    ])
    func lineDecides(line: Int, type: String) {
        let result = Self.outcome(seededAt: line)
        #expect(result.named == [type])
        #expect(result.possible == [type])
        #expect(result.unnamed.isEmpty)
    }

    @Test("an idempotency seed names the declaration its call is in")
    func idempotencySeedPointsIntoTheBody() {
        #expect(Self.outcome(seededAt: 8, 9, kind: .idempotency).named == ["[UInt8]"])
        // On a private function the linter changes the kind and keeps the call's line and the effect.
        let effect = SeedEffect(declared: .idempotent, resolved: .nonIdempotent, provenance: .declared)
        let demoted = Self.outcome(seededAt: 8, 9, kind: .restrictedFunction, effect: effect)
        #expect(demoted.named == ["[UInt8]"])
        #expect(demoted.unnamed.isEmpty)
    }

    @Test("every seeded overload is named, and an unseeded one is not")
    func everySeededOverloadIsNamed() {
        #expect(Self.outcome(seededAt: 2, 5, 12).named == ["String", "[UInt8]", "Double"])
        #expect(Self.outcome(seededAt: 5, 12).named == ["[UInt8]", "Double"])
    }

    @Test("two overloads on one line are both named")
    func overloadsSharingALine() {
        let oneLine = "enum Parser { func parse(_ a: Int) -> Int { a }; func parse(_ b: Bool) -> Int { 1 } }"
        #expect(Self.outcome(seededAt: 1, 1, source: oneLine).named == ["Int", "Bool"])
    }

    // MARK: - A line that fits nothing

    @Test("with no seed landing, the name decides: one function per seeded line, the rest reported")
    func nameDecidesWhenNoSeedLands() {
        let one = Self.outcome(seededAt: 90)
        #expect(one.named == ["String"])
        #expect(one.possible == ["String", "[UInt8]", "Double"])
        #expect(one.unnamed == ["[UInt8]", "Double"])

        let all = Self.outcome(seededAt: 90, 91, 92)
        #expect(all.named == ["String", "[UInt8]", "Double"])
        #expect(all.unnamed.isEmpty)
    }

    @Test("idempotency seeds that land nowhere are one claim, not one per call")
    func movedIdempotencySeedsAreOneClaim() {
        #expect(Self.outcome(seededAt: 90, 91, kind: .idempotency).named == ["String"])
    }

    @Test("by name, the best-ranked declaration goes first and an unfit one never")
    func rankDecidesAmongNamesakes() {
        let result = Self.outcome(seededAt: 90) { summary in
            ["[UInt8]": 1, "Double": 0][summary.parameters.first?.typeText ?? ""]
        }
        #expect(result.named == ["Double"])
        #expect(result.unnamed.isEmpty)
    }

    @Test("rank never overrules a line")
    func lineOutranksRank() {
        #expect(Self.outcome(seededAt: 2) { _ in nil }.named == ["String"])
    }

    /// The linter seeds both branches of an `#if`, functions nested in functions, and unavailable ones;
    /// the scan records none of the three. Such a seed is fresh and must not move to a namesake.
    @Test("once a seed of the name has landed, a leftover one moves nowhere")
    func leftoverSeedMovesNowhere() {
        let result = Self.outcome(seededAt: 2, 90)
        #expect(result.named == ["String"])
        #expect(result.possible == ["String"])
        #expect(result.unnamed == ["[UInt8]", "Double"])
    }

    @Test("a line inside another overload's body is not that overload")
    func bodyLineIsNotTheDeclaration() {
        let result = Self.outcome(seededAt: 2, 8)
        #expect(result.named == ["String"])
        #expect(result.unnamed == ["[UInt8]", "Double"])
    }

    // MARK: - Files

    @Test("a seed for another file names nothing")
    func otherFileNamesNothing() {
        #expect(Self.outcome(seededAt: 2, file: "Lexer.swift").named.isEmpty)
    }

    @Test("a seed names the file its path ends in, not another with the same basename")
    func pathDecidesBetweenLikeNamedFiles() {
        let files = ["/abs/A/Parser.swift", "/abs/B/Parser.swift"]
        let summaries = files.flatMap { FunctionScanner.scan(source: Self.source, file: $0) }
        let seeded = SeededDeclarations(
            seeds: [SeedManifest.Seed(file: "B/Parser.swift", line: 2, symbol: "parse")], among: summaries
        )
        #expect(summaries.filter(seeded.names).map(\.location.file) == ["/abs/B/Parser.swift"])
        #expect(seeded.unnamed.isEmpty)
    }

    /// A whole-package manifest against one target's sources.
    @Test("a seed for a like-named file outside the scan names nothing, and is not reported")
    func seedForAFileOutsideTheScan() {
        #expect(Self.outcome(seededAt: 2, 90, file: "Other/Parser.swift").possible.isEmpty)
        #expect(Self.outcome(seededAt: 2, 90, file: "Other/Parser.swift").unnamed.isEmpty)
    }

    @Test("each file decides alone: a seed landing in one does not settle a like-named one", arguments: [2, 80, 90])
    func filesDecideAlone(lineInA: Int) {
        let only = "enum Parser { static func parse(_ value: Bool) -> Int { 1 } }"
        let summaries = FunctionScanner.scan(source: Self.source, file: "/abs/A/Parser.swift")
            + FunctionScanner.scan(source: only, file: "/abs/B/Parser.swift")
        let seeded = SeededDeclarations(
            seeds: [
                SeedManifest.Seed(file: "A/Parser.swift", line: lineInA, symbol: "parse"),
                SeedManifest.Seed(file: "B/Parser.swift", line: 80, symbol: "parse"),
            ],
            among: summaries
        )
        #expect(summaries.filter(seeded.names).map { $0.parameters.first?.typeText } == ["String", "Bool"])
        #expect(seeded.unnamed.allSatisfy { $0.location.file == "/abs/A/Parser.swift" })
    }

    @Test("two files with one basename each keep their function")
    func sameBasenameInTwoFiles() {
        let summaries = ["/a/Parser.swift", "/b/Parser.swift"].flatMap {
            FunctionScanner.scan(source: Self.source, file: $0)
        }
        let seeded = SeededDeclarations(
            seeds: [SeedManifest.Seed(file: "Parser.swift", line: 2, symbol: "parse")], among: summaries
        )
        #expect(summaries.filter(seeded.names).map(\.location.file) == ["/a/Parser.swift", "/b/Parser.swift"])
    }
}
