import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// A rule about state starts at 40 at most, below Strong, so only a passed check can make it one that
/// drift warns about or the baseline keeps (#870).
@Suite("drift-interaction and --update-baseline count a passed check")
struct DriftInteractionVerifyEvidenceTests {

    private typealias Discover = SwiftInferCommand.DiscoverInteraction

    /// Three idempotence rules, enough for a bridge if the bridge triage counted checks too.
    private static let source = """
    struct Inbox {
        struct State { var count: Int }
        enum Action { case refresh, clear, reset }
        static func reduce(_ s: State, _ a: Action) -> State { return s }
    }
    """

    @Test("a rule that passed its check is warned about, until the baseline has it")
    func passedRuleWarnsUntilBaselined() throws {
        let root = try makeCheckedPackage()
        defer { try? FileManager.default.removeItem(at: root) }

        let before = try drift(in: root)
        #expect(before.summary == "3 drift warnings emitted.")
        #expect(before.warnings.count == 3)
        #expect(before.warnings.allSatisfy {
            $0.hasPrefix("warning: drift: new Verified idempotence invariant 0x")
        })

        #expect(try updateBaseline(in: root).contains("(3 entries)."))
        #expect(try drift(in: root).summary == "No drift detected.")
    }

    @Test("a check of an older version of the file counts for neither")
    func staleCheckCountsForNeither() throws {
        let root = try makeCheckedPackage()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(Self.source + "\n// edited\n", in: root)

        #expect(try drift(in: root).summary == "No drift detected.")
        #expect(try updateBaseline(in: root).contains("(0 entries)."))
    }

    @Test("both triages still see the rules as they were before their checks")
    func triagesKeepTheTierBeforeTheCheck() throws {
        let root = try makeCheckedPackage()
        defer { try? FileManager.default.removeItem(at: root) }

        let bridges = TriageRecordingOutput()
        try Discover.run(target: "MyApp", workingDirectory: root, output: bridges, interactiveBridges: true)
        #expect(bridges.text.contains("No bridges fire"))

        let suggestions = try Discover.collectSuggestions(target: "MyApp", workingDirectory: root)
        try Discover.run(
            target: "MyApp",
            workingDirectory: root,
            output: TriageRecordingOutput(),
            interactive: true,
            promptInput: TriageRecordingPromptInput(scriptedLines: suggestions.map { _ in "a" })
        )
        let decisions = InteractionDecisionsLoader.load(startingFrom: root).decisions.records
        #expect(decisions.count == suggestions.count)
        #expect(decisions.allSatisfy { [.likely, .possible].contains($0.tier) })
    }

    // MARK: - Helpers

    private func drift(in root: URL) throws -> (summary: String, warnings: [String]) {
        let output = TriageRecordingOutput()
        let diagnostics = TriageRecordingDiagnosticOutput()
        try SwiftInferCommand.DriftInteraction.run(
            target: "MyApp",
            workingDirectory: root,
            directory: root.appendingPathComponent("Sources/MyApp"),
            output: output,
            diagnostics: diagnostics
        )
        return (output.text, diagnostics.lines)
    }

    private func updateBaseline(in root: URL) throws -> String {
        let output = TriageRecordingOutput()
        try Discover.run(target: "MyApp", workingDirectory: root, output: output, updateBaseline: true)
        return output.text
    }

    private func write(_ source: String, in root: URL) throws {
        try Data(source.utf8).write(to: root.appendingPathComponent("Sources/MyApp/Inbox.swift"))
    }

    /// A package whose three idempotence rules passed their checks, recorded as `verify-interaction` does.
    private func makeCheckedPackage() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DriftInteractionVE-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/MyApp"), withIntermediateDirectories: true
        )
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
        try write(Self.source, in: root)

        let rules = try Discover.collectSuggestions(target: "MyApp", workingDirectory: root)
            .filter { $0.family == .idempotence }
        try #require(rules.count == 3)
        for rule in rules {
            _ = VerifyEvidenceRecorder.record(
                VerifyEvidence(
                    identityHash: rule.identity.normalized,
                    template: rule.family.rawValue,
                    outcome: .measuredBothPass,
                    detail: "totalRuns=1024 clean=1024",
                    capturedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    swiftInferVersion: "1.160.0",
                    subjectFingerprint: InteractionSubjectFingerprint.of(location: rule.reducerLocation)
                ),
                packageRoot: root
            )
        }
        return root
    }
}
