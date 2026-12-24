@testable import SwiftInferCLI
import SwiftInferCore
import SwiftInferTemplates
import Testing

/// #755: the `--seeds` fallbacks joined on `(file, bare name)`, so of several functions sharing a name
/// in one file only the first got a law, and none did once any of them had a better suggestion.
@Suite("discover --seeds — same-named functions in one file")
struct SameNamedSeedTests {

    private final class Recorded: DiagnosticOutput, @unchecked Sendable {
        private(set) var lines: [String] = []

        func writeDiagnostic(_ line: String) { lines.append(line) }

        var unnamed: [String] { lines.filter { $0.contains("nothing says whether it means this one") } }
    }

    private static let source = """
    enum Parser {
        /// Returns the length of the text, or zero when it is empty.
        static func parse(_ text: String) -> Int { text.count }
        /// Returns the number of bytes, or zero when there are none.
        static func parse(_ bytes: [UInt8]) -> Int { bytes.count }
    }
    struct Log {
        var count = 0
        mutating func add(_ text: String) { count += text.count }
        mutating func add(_ bytes: [UInt8]) { count += bytes.count }
    }
    """

    private static let summaries = FunctionScanner.scan(source: source, file: "Parser.swift")

    private static func seeds(_ symbol: String, _ lines: Int..., kind: SeedKind = .pureFunction) -> SeedManifest {
        SeedManifest(seeds: lines.map { .init(file: "Parser.swift", line: $0, symbol: symbol, kind: kind) })
    }

    private static func determinism(
        _ manifest: SeedManifest,
        covered: [Suggestion] = [],
        restricted: Bool = false,
        diagnostics: Recorded = Recorded()
    ) -> [Int?] {
        let laws = SwiftInferCommand.Discover.synthesizeGenericLaws(
            for: manifest,
            summaries: restricted ? [] : summaries,
            covered: covered,
            diagnostics: diagnostics,
            restrictedFunctions: restricted
                ? summaries.map { RestrictedFunction(summary: $0, restriction: .notVisibleToTests) } : []
        )
        return laws.map { $0.evidence.first?.location.line }
    }

    @Test("both seeded overloads earn the law", arguments: [false, true])
    func bothSeeded(restricted: Bool) {
        let diagnostics = Recorded()
        #expect(Self.determinism(Self.seeds("parse", 3, 5), restricted: restricted, diagnostics: diagnostics) == [3, 5])
        #expect(diagnostics.unnamed.isEmpty)
    }

    @Test("only the overload the seed names earns the law", arguments: [3, 5])
    func onlyTheSeededOne(line: Int) {
        #expect(Self.determinism(Self.seeds("parse", line)) == [line])
    }

    @Test("a better suggestion for one overload leaves the other its law")
    func coverageIsPerFunction() throws {
        let first = try #require(Self.summaries.first { $0.name == "parse" })
        let better = Suggestion(
            templateName: "input-totality",
            evidence: [first.inferenceEvidence],
            score: Score(signals: []),
            generator: .m1Placeholder,
            explainability: ExplainabilityBlock(whySuggested: [], whyMightBeWrong: []),
            identity: SuggestionIdentity(canonicalInput: "input-totality|parse")
        )
        #expect(Self.determinism(Self.seeds("parse", 3, 5), covered: [better]) == [5])
    }

    @Test("a stale line gives the first one the law, and names the one skipped")
    func staleSeedIsSaidOutLoud() {
        let diagnostics = Recorded()
        #expect(Self.determinism(Self.seeds("parse", 90), diagnostics: diagnostics) == [3])
        #expect(diagnostics.unnamed.count == 1)
        #expect(diagnostics.unnamed.first?.contains("(Parser.swift:5") == true, "\(diagnostics.unnamed)")
    }

    @Test("both seeded mutators earn both mutator laws")
    func bothMutators() {
        let laws = SwiftInferCommand.Discover.synthesizeMutatorLaws(
            for: Self.seeds("add", 9, 10, kind: .pureMutator),
            summaries: Self.summaries,
            covered: [],
            diagnostics: Recorded()
        )
        #expect(laws.map { $0.evidence.first?.location.line } == [9, 9, 10, 10])
        #expect(Set(laws.map(\.identity)).count == 4)
    }

    @Test("each documented overload gets its docstring advice, in the half its seed puts it")
    func docstringAdvice() {
        let advice = SwiftInferCommand.Discover.docstringAdvice(
            summaries: Self.summaries,
            suggestions: [],
            unfocusedSuggestions: [],
            seedManifest: Self.seeds("parse", 5)
        )
        #expect(advice.seeded.map(\.location.line) == [5])
        #expect(advice.unseeded.map(\.location.line) == [3])
    }

    @Test("docstring advice does not call a function unseeded when the seed cannot say which it meant")
    func docstringAdviceUnderAMovedSeed() {
        let advice = SwiftInferCommand.Discover.docstringAdvice(
            summaries: Self.summaries, suggestions: [], unfocusedSuggestions: [], seedManifest: Self.seeds("parse", 90)
        )
        #expect(advice.seeded.map(\.location.line) == [3, 5])
        #expect(advice.unseeded.isEmpty)
    }

    @Test("a static and an instance method with one signature are one row that says so")
    func sharedIdentityIsOneRow() throws {
        let diagnostics = Recorded()
        let page = """
        struct Page {
            static func html(_ svg: String) -> String { svg }
            func html(_ svg: String) -> String { Self.html(svg) }
        }
        """
        let laws = SwiftInferCommand.Discover.synthesizeGenericLaws(
            for: Self.seeds("html", 2, 3),
            summaries: FunctionScanner.scan(source: page, file: "Parser.swift"),
            covered: [],
            diagnostics: diagnostics
        )
        let law = try #require(laws.first)
        #expect(laws.count == 1)
        #expect(law.explainability.whySuggested.contains { $0.contains("2 DIFFERENT declarations") })
        #expect(diagnostics.lines.contains { $0.hasPrefix("synthesized 1 generic") }, "\(diagnostics.lines)")
    }
}
