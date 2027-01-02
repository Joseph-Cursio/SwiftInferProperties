import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #835: accepting or rejecting a suggestion takes it off the plain `discover` list, which says how many are
/// gone. Skipping it only means "not now", so the next `--interactive` run asks again. The baseline still
/// gets every suggestion.
@Suite("What discover does with a suggestion that was decided on")
final class DecidedSuggestionsTests {

    private let now = Date(timeIntervalSince1970: 1_779_012_000)
    private let root: URL
    private var target: URL { root.appendingPathComponent("Sources/Demo") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Decided-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/Demo"), withIntermediateDirectories: true
        )
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
        try Data("""
        func normalize(_ text: String) -> String { text.lowercased() }
        func canonicalize(_ text: String) -> String { text.uppercased() }
        """.utf8).write(to: root.appendingPathComponent("Sources/Demo/Demo.swift"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func suggestions() throws -> [Suggestion] {
        try SwiftInferCommand.Discover.collectVisibleSuggestions(
            directory: target, diagnostics: TriageRecordingDiagnosticOutput()
        ).suggestions
    }

    private func decide(_ decision: Decision) throws {
        let first = try #require(suggestions().first)
        try DecisionsLoader.record(
            [
                DecisionRecord(
                    identityHash: first.identity.normalized, template: first.templateName,
                    scoreAtDecision: first.score.total, tier: first.score.tier, decision: decision, timestamp: now
                ),
            ],
            at: DecisionsLoader.defaultPath(for: root)
        )
    }

    /// What `discover` printed, and its warnings.
    private func discover(
        statsOnly: Bool = false, updateBaseline: Bool = false
    ) throws -> (said: String, warned: [String]) {
        let (output, diagnostics) = (TriageRecordingOutput(), TriageRecordingDiagnosticOutput())
        try SwiftInferCommand.Discover.run(
            directory: target, output: output, statsOnly: statsOnly, updateBaseline: updateBaseline,
            diagnostics: diagnostics
        )
        return (output.lines.joined(separator: "\n"), diagnostics.lines)
    }

    private static let notice = "1 suggestion is hidden, as already accepted or rejected in .swiftinfer/decisions.json."

    @Test("accepted or rejected, it is no longer listed", arguments: [
        Decision.accepted, .acceptedAsConformance, .rejected
    ])
    func settled(decision: Decision) throws {
        try #require(suggestions().count == 2)
        #expect(try discover().said.contains("2 suggestions."))
        #expect(try !discover().said.contains("hidden"))
        try decide(decision)
        #expect(try discover().said.contains("1 suggestion.\n"))
        #expect(try discover().said.contains(Self.notice))
        #expect(try discover(statsOnly: true).said.contains("1 suggestion across 1 template."))
        #expect(try discover(statsOnly: true).said.contains(Self.notice))
        // What drift and the index read.
        #expect(try suggestions().count == 2)
    }

    @Test("skipped, it is listed, and the next --interactive run asks about it again")
    func skipped() throws {
        try decide(.skipped)
        let said = try discover().said
        #expect(said.contains("2 suggestions.") && !said.contains("hidden"))
        let output = TriageRecordingOutput()
        let path = DecisionsLoader.defaultPath(for: root)
        try SwiftInferCommand.Discover.runInteractive(
            suggestions: suggestions(), packageRoot: root,
            context: makeTriageContext(
                prompt: TriageRecordingPromptInput(scriptedLines: ["n", "n"]), output: output, outputDirectory: root
            )
        )
        #expect(output.lines.contains { $0.hasPrefix("[1/2]") })
        #expect(try JSONArtifactStore<Decisions>.readable(at: path).records.map(\.decision) == [.rejected, .rejected])
    }

    /// What a merge leaves when somebody keeps both sides of the conflict.
    @Test("with two records, the newest counts, wherever it is in the file", arguments: [true, false])
    func twoRecords(newestLast: Bool) throws {
        let all = try suggestions()
        let path = DecisionsLoader.defaultPath(for: root)
        func record(_ suggestion: Suggestion, _ decision: Decision, daysAgo: Double) -> DecisionRecord {
            DecisionRecord(
                identityHash: suggestion.identity.normalized, template: suggestion.templateName,
                scoreAtDecision: suggestion.score.total, tier: suggestion.score.tier, decision: decision,
                timestamp: now.addingTimeInterval(-86_400 * daysAgo)
            )
        }
        let pair = [record(all[0], .skipped, daysAgo: 30), record(all[0], .rejected, daysAgo: 1)]
        let records = (newestLast ? pair : pair.reversed()) + [record(all[1], .rejected, daysAgo: 1)]
        try DecisionsLoader.write(Decisions(records: records), to: path)
        let before = try Data(contentsOf: path)
        #expect(try discover().said.contains("2 suggestions are hidden"))
        let output = TriageRecordingOutput()
        try SwiftInferCommand.Discover.runInteractive(
            suggestions: all, packageRoot: root,
            context: makeTriageContext(
                prompt: TriageRecordingPromptInput(scriptedLines: [""]), output: output, outputDirectory: root
            )
        )
        #expect(output.text.contains("No new suggestions to triage."))
        #expect(try Data(contentsOf: path) == before)
    }

    @Test("--update-baseline keeps what the list hides")
    func baseline() throws {
        try decide(.rejected)
        let said = try discover(updateBaseline: true).said
        #expect(said.contains("(2 entries)") && said.contains(Self.notice))
        let baseline = try JSONArtifactStore<Baseline>.readable(at: BaselineLoader.defaultPath(for: root))
        #expect(try Set(baseline.entries.map(\.identityHash)) == Set(suggestions().map(\.identity.normalized)))
    }

    @Test("a decisions file that can't be read gives a warning, and hides nothing")
    func unreadable() throws {
        try decide(.rejected)
        try Data("<<<<<<< HEAD\n".utf8).write(to: DecisionsLoader.defaultPath(for: root))
        let (said, warned) = try discover()
        #expect(said.contains("2 suggestions.") && !said.contains("hidden"))
        #expect(warned.contains { $0.hasPrefix("warning: could not parse decisions at") })
    }
}
