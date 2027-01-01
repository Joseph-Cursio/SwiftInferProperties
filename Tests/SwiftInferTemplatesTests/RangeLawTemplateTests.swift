import SwiftInferCore
@testable import SwiftInferTemplates
import Testing

/// The two range laws, from SwiftLintRuleStudioCore's survivors: `rulesAdded(from:to:)`, whose
/// `&&` → `||` mutant selects every version, and `AnalysisProgress.progress`, documented as
/// "(0.0 to 1.0)" and called by no test.
@Suite("range laws — an empty range selects nothing; a result stays in its documented range")
struct RangeLawTemplateTests {

    private static let source = """
        public enum Deprecations {
            public static func rulesAdded(from fromVersion: String, to toVersion: String) -> [String] { [] }
            public static func rulesBetween(from fromVersion: String, through toVersion: String) -> [String] { [] }
            public static func mixed(from start: Int, to end: String) -> [String] { [] }
            public static func count(from start: Int, to end: Int) -> Int { 0 }
        }
        public struct Progress {
            public let done: Int
            public let total: Int?
            /// Fraction of files processed (0.0 to 1.0)
            public var progress: Double { 0 }
            /// A percentage, between 0 and 100.
            public var percent: Int { 0 }
            /// Either 0...1 or 0...100, depending.
            public var ambiguous: Double { 0 }
            /// Index into the table.
            public var index: Int { 0 }
            /// Unit interval, half-open: 0..<1
            public var halfOpen: Double { 0 }
        }
        public struct Walker {
            public func steps(from start: Int, to end: Int) -> [Int] { [] }
        }
        """

    private static func summary(_ name: String) throws -> FunctionSummary {
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Ranges.swift")
        return try #require(corpus.summaries.first { $0.name == name })
    }

    // MARK: - empty-range

    @Test("a static from:to: over one type returning a collection is a range selection")
    func emptyRangeApplies() throws {
        let suggestion = try #require(EmptyRangeTemplate.suggest(for: try Self.summary("rulesAdded")))
        #expect(suggestion.templateName == "empty-range")
        #expect(suggestion.score.tier == .likely)
        #expect(suggestion.explainability.whyMightBeWrong.first?.contains("f(from: v, to: v).isEmpty") == true)
    }

    @Test("not a range selection", arguments: ["rulesBetween", "mixed", "count", "steps"])
    func emptyRangeDeclines(name: String) throws {
        #expect(EmptyRangeTemplate.suggest(for: try Self.summary(name)) == nil)
    }

    @Test("the stub passes one drawn bound as both ends")
    func emptyRangeStub() throws {
        let suggestion = try #require(EmptyRangeTemplate.suggest(for: try Self.summary("rulesAdded")))
        let evidence = try #require(suggestion.evidence.first)
        let callee = try #require(CalleeReference(evidence: evidence))
        let stub = LiftedTestEmitter.emptyRange(
            callee: callee, bound: ("String", "Gen<String>.string()"),
            seed: SamplingSeed.derive(from: suggestion.identity)
        )
        #expect(stub.contains("Deprecations.rulesAdded(from: value, to: value).isEmpty"), "got:\n\(stub)")
    }

    // MARK: - documented-range

    @Test("the range shapes doc comments use", arguments: [
        ("Fraction of files processed (0.0 to 1.0)", "0.0", "1.0"),
        ("A ratio in 0...1.", "0", "1"),
        ("Clamped to [0, 255].", "0", "255"),
        ("A percentage, between 0 and 100.", "0", "100"),
        ("Ranges from -1 to 1.", "-1", "1"),
        ("Opacity, 0.0…1.0", "0.0", "1.0"),
        ("Between 0 and 1.", "0", "1"),
        ("From 0 to 1.", "0", "1"),
        ("FROM 0 THROUGH 1.", "0", "1"),
    ])
    func rangeShapes(doc: String, lower: String, upper: String) {
        #expect(DocumentedRangeTemplate.statedRange(in: doc) == DocumentedRange(lower: lower, upper: upper))
    }

    @Test("no range, several ranges, a reversed range, or a half-open one", arguments: [
        "Index into the table.", "Either 0...1 or 0...100, depending.", "From 10 to 1, counting down.",
        "Unit interval, half-open: 0..<1", "Version 1.2 to 1.3 of the format",
    ])
    func noRange(doc: String) {
        // The last is not one of the shapes: a bare `a to b` is read only inside parentheses or
        // after `from`, because prose names versions and spans that way.
        #expect(DocumentedRangeTemplate.statedRange(in: doc) == nil)
    }

    /// The texts are as `DocCommentExtractor` joins them: one line, whose items keep their bullets (#850).
    @Test("a range given for an argument or an error is not the result's", arguments: [
        "The width of the bar in points. - Parameter progress: how much is done, from 0 to 1.",
        "The width. - Parameters:   - progress: from 0 to 1.   - scale: in points.",
        "- parameter `progress`: between 0 and 1",
        "The width. - Throws: `RangeError` outside 0...1.",
        "The width. - Returns: points. - Parameter progress: from 0 to 1.",
        "The width of the bar. - Precondition: `x` is between 0 and 1.", "The width. - Requires: x in 0...1.",
        "Maps a progress of 0...1 to a width. - Parameter scale: from 1 to 300.",
    ])
    func argumentRange(doc: String) {
        #expect(DocumentedRangeTemplate.statedRange(in: doc) == nil)
    }

    @Test("the result's range is read beside an argument's", arguments: [
        "The share, from 0 to 1. - Parameter level: from 0 to 1.",
        "The share, from 0 to 1. - Parameter level: any.",
        "The share. - Parameter level: from 0 to 10. - Returns: a value between 0 and 1.",
        "The share. - Parameters:   - level: in 0..<10.   - scale: [1, 5] - Throws: never. - Returns: 0...1",
        "- Returns: from 0 to 1. - Parameter level: not limited.",
        "A scale - parameter free, from 0 to 1.",
    ])
    func resultRangeBesideAnArgument(doc: String) {
        #expect(DocumentedRangeTemplate.statedRange(in: doc) == DocumentedRange(lower: "0", upper: "1"))
    }

    @Test("a range its own sentence denies is not read", arguments: [
        "How bright the light is. Not limited to 0...1.",
        "It isn't kept between 0 and 1.", "It isn’t kept between 0 and 1.",
        "The result can never be relied on to be in [0, 1].",
        "A ratio (0.5 is half) that is not clamped to 0...1.",
        "0...1 is not guaranteed.", "The range from 0 to 1 isn't enforced, so check it.",
        "Between 0 and 1, but not guaranteed.", "From 0 to 1 (not clamped).", "From 0 to 1, unclamped.",
        "Usually from 0 to 1, though this isn't enforced.", "0...1; the code doesn't check it, and it is not kept.",
        "From 0 to 1, but not always.",
    ])
    func deniedRange(doc: String) {
        #expect(DocumentedRangeTemplate.statedRange(in: doc) == nil)
    }

    @Test("a denial of something else leaves the range", arguments: [
        "This is not slow. Between 0 and 1.",
        "Between 0 and 1. It is not rounded.",
        "A share between 0 and 1, not a percentage.",
        "Lies between 0 and 1 and is never NaN.",
        "The share (0 to 1). Not limited to 0...100 by the caller.",
        "Does not round - Returns: from 0 to 1",
        "Never leaves 0...1.", "The result never falls outside 0...1.", "It can't be outside 0...1.",
        "Clamped to 0...1 no matter the input.", "If there is no total, 0; otherwise a fraction from 0 to 1.",
    ])
    func denialElsewhere(doc: String) {
        #expect(DocumentedRangeTemplate.statedRange(in: doc) == DocumentedRange(lower: "0", upper: "1"))
    }

    @Test("a numeric member documenting its range is proposed, carrying the bounds")
    func documentedRangeApplies() throws {
        let suggestion = try #require(DocumentedRangeTemplate.suggest(for: try Self.summary("progress")))
        #expect(suggestion.templateName == "documented-range")
        #expect(suggestion.score.tier == .likely)
        #expect(suggestion.match?.documentedRangeMatch
            == DocumentedRange(lower: "0.0", upper: "1.0", resultTypeName: "Double"))
        let integer = try #require(DocumentedRangeTemplate.suggest(for: try Self.summary("percent")))
        #expect(integer.match?.documentedRangeMatch
            == DocumentedRange(lower: "0", upper: "100", resultTypeName: "Int"))
    }

    @Test("not proposed without exactly one closed range", arguments: ["ambiguous", "index", "halfOpen"])
    func documentedRangeDeclines(name: String) throws {
        #expect(DocumentedRangeTemplate.suggest(for: try Self.summary(name)) == nil)
    }

    @Test("the stub checks the result as a Double against the stated bounds")
    func documentedRangeStub() throws {
        let suggestion = try #require(DocumentedRangeTemplate.suggest(for: try Self.summary("progress")))
        let evidence = try #require(suggestion.evidence.first)
        let callee = try #require(CalleeReference(evidence: evidence))
        let stub = LiftedTestEmitter.withinDocumentedRange(
            callee: callee,
            range: DocumentedRange(lower: "0.0", upper: "1.0"),
            seed: SamplingSeed.derive(from: suggestion.identity),
            generators: ["Progress.gen()"],
            failureLabel: "progress left its documented range",
            argumentTypes: ["Progress"]
        )
        #expect(stub.contains("(0.0 ... 1.0 as ClosedRange<Double>).contains(Double(value.progress))"), "got:\n\(stub)")
    }

    /// In step with verify's composer: a correct `Float` clamp to 0.3 widens to 0.30000001192…,
    /// above the `Double` 0.3, so the bounds round through `Float` first.
    @Test("the stub rounds the bounds through Float for a Float result")
    func documentedRangeStubFloat() throws {
        let suggestion = try #require(DocumentedRangeTemplate.suggest(for: try Self.summary("progress")))
        let evidence = try #require(suggestion.evidence.first)
        let callee = try #require(CalleeReference(evidence: evidence))
        let stub = LiftedTestEmitter.withinDocumentedRange(
            callee: callee,
            range: DocumentedRange(lower: "0.0", upper: "0.3", resultTypeName: "Float"),
            seed: SamplingSeed.derive(from: suggestion.identity),
            generators: ["Progress.gen()"],
            failureLabel: "progress left its documented range",
            argumentTypes: ["Progress"]
        )
        #expect(stub.contains("(Double(Float(0.0)) ... Double(Float(0.3)) as ClosedRange<Double>)"), "got:\n\(stub)")
    }

    /// `-10...-1` lexes `...-` as one operator and does not compile; the bounds are spaced, as in
    /// verify's composer, so a negative upper bound spells a range.
    @Test("the stub spaces the bounds so a negative upper bound parses")
    func documentedRangeStubNegativeUpper() throws {
        let suggestion = try #require(DocumentedRangeTemplate.suggest(for: try Self.summary("progress")))
        let evidence = try #require(suggestion.evidence.first)
        let callee = try #require(CalleeReference(evidence: evidence))
        let stub = LiftedTestEmitter.withinDocumentedRange(
            callee: callee,
            range: DocumentedRange(lower: "-10", upper: "-1"),
            seed: SamplingSeed.derive(from: suggestion.identity),
            generators: ["Progress.gen()"],
            failureLabel: "progress left its documented range",
            argumentTypes: ["Progress"]
        )
        #expect(stub.contains("(-10 ... -1 as ClosedRange<Double>)"), "got:\n\(stub)")
        #expect(!stub.contains("...-"), "got:\n\(stub)")
    }
}
