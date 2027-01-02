import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #872: `discover-interaction --interactive` asks only about the rules that the plain list shows, and not
/// again about one that was accepted or rejected.
@Suite("Which rules discover-interaction --interactive asks about")
final class InteractionTriageQuestionsTests {

    private typealias Discover = SwiftInferCommand.DiscoverInteraction

    private let now = Date(timeIntervalSince1970: 1_779_012_000)
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Questions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/Demo"), withIntermediateDirectories: true
        )
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
        try Data("""
        struct Inbox {
            struct State { var count: Int }
            enum Action { case refresh, clear }
            static func reduce(_ s: State, _ a: Action) -> State { return s }
        }
        """.utf8).write(to: root.appendingPathComponent("Sources/Demo/Inbox.swift"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// The two Likely rules, `.refresh` and `.clear`.
    private func likely() throws -> [InteractionInvariantSuggestion] {
        let found = try Discover.collectSuggestions(target: "Demo", workingDirectory: root)
        try #require(found.contains { $0.tier == .possible })
        let likely = found.filter { $0.tier == .likely }
        try #require(likely.count == 2)
        return likely
    }

    private func decide(_ suggestion: InteractionInvariantSuggestion, _ decision: InteractionDecision) throws {
        try InteractionDecisionsLoader.record(
            [
                InteractionDecisionRecord(
                    identityHash: suggestion.identity.normalized, family: suggestion.family,
                    scoreAtDecision: suggestion.score, tier: suggestion.tier,
                    reducerQualifiedName: suggestion.reducerQualifiedName, decision: decision, timestamp: now
                ),
            ],
            at: InteractionDecisionsLoader.defaultPath(for: root)
        )
    }

    /// The identities asked about, in order.
    private func asked(includePossible: Bool = false) throws -> (identities: [String], said: String) {
        let output = TriageRecordingOutput()
        try Discover.run(
            target: "Demo", workingDirectory: root, output: output, includePossible: includePossible,
            interactive: true, promptInput: TriageRecordingPromptInput(scriptedLines: []),
            diagnostics: TriageRecordingDiagnosticOutput()
        )
        // The list printed after the questions is one line of output, which starts with its count.
        let identities = output.lines.filter { $0.hasPrefix("Identity:  ") }.map { String($0.dropFirst(11)) }
        return (identities, output.text)
    }

    @Test("accepted or rejected, it isn't asked about again", arguments: [
        InteractionDecision.accepted, .acceptedAsConformance, .rejected
    ])
    func settled(decision: InteractionDecision) throws {
        let rules = try likely()
        try decide(rules[0], decision)
        #expect(try asked().identities == [rules[1].identity.display])
        try decide(rules[1], decision)
        let (identities, said) = try asked()
        #expect(identities.isEmpty)
        #expect(said.contains("No new suggestions to triage."))
    }

    /// `accept-interaction` has no `--sources`, so the help names the way that is left.
    @Test("deleting a decision's record, as the help says to do with --sources, asks about the rule again")
    func recordDeleted() throws {
        // The help is wrapped, so its words are compared.
        let help = Discover.helpMessage(columns: 200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(help.contains("with --sources, delete its record from that file instead"))

        func asked() throws -> Int {
            let output = TriageRecordingOutput()
            try Discover.run(
                roots: [.init(label: "App", directory: root.appendingPathComponent("Sources/Demo"))],
                workingDirectory: root, output: output, interactive: true,
                promptInput: TriageRecordingPromptInput(scriptedLines: ["n", "a"]),
                diagnostics: TriageRecordingDiagnosticOutput(), firstSeenAt: now
            )
            return output.lines.filter { $0.hasPrefix("Identity:  ") }.count
        }
        #expect(try asked() == 2)
        #expect(try asked() == 0)
        let path = InteractionDecisionsLoader.defaultPath(for: root)
        var file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        file["records"] = Array(try #require(file["records"] as? [Any]).dropLast())
        try JSONSerialization.data(withJSONObject: file).write(to: path)
        #expect(try asked() == 1)
    }

    @Test("skipped, it is asked about again")
    func skipped() throws {
        let rules = try likely()
        try decide(rules[0], .skipped)
        #expect(try asked().identities == rules.map(\.identity.display))
    }

    @Test("a Possible rule is asked about only with --include-possible")
    func possible() throws {
        let all = try Discover.collectSuggestions(target: "Demo", workingDirectory: root)
        #expect(try asked().identities == likely().map(\.identity.display))
        #expect(try asked(includePossible: true).identities == all.map(\.identity.display))
    }

    @Test("a rule that failed its check isn't asked about, even with --include-possible", arguments: [true, false])
    func refuted(includePossible: Bool) throws {
        let rule = try likely()[0]
        _ = VerifyEvidenceRecorder.record(
            VerifyEvidence(
                identityHash: rule.identity.normalized, template: rule.family.rawValue,
                outcome: .measuredDefaultFails, detail: "at sequence index 2", capturedAt: now,
                swiftInferVersion: "1.160.0",
                subjectFingerprint: InteractionSubjectFingerprint.of(location: rule.reducerLocation)
            ),
            packageRoot: root
        )
        let identities = try asked(includePossible: includePossible).identities
        #expect(!identities.isEmpty && !identities.contains(rule.identity.display))
    }

    @Test("a bridge is asked about until every one of its rules is accepted or rejected")
    func bridges() throws {
        let rules = try likely()
        let bridge = BridgeSuggestion(
            identity: SuggestionIdentity(canonicalInput: "bridge"),
            reducerQualifiedName: "Inbox.reduce", stateTypeName: "State",
            peers: rules.map { PeerProposal(family: $0.family, kitProtocolName: "P", invariants: [$0]) },
            firstSeenAt: now
        )
        func said() throws -> String {
            let output = TriageRecordingOutput()
            try InteractionBridgeInteractiveTriage.run(
                bridges: [bridge], packageRoot: root,
                inputs: InteractionBridgeInteractiveTriage.Inputs(
                    prompt: TriageRecordingPromptInput(scriptedLines: []), output: output,
                    diagnostics: TriageRecordingDiagnosticOutput(), dryRun: false, now: now
                )
            )
            return output.text
        }
        try decide(rules[0], .acceptedAsConformance)
        try decide(rules[1], .skipped)
        #expect(try said().contains("[1/1] [Bridge Proposal]"))
        try decide(rules[1], .rejected)
        #expect(try said() == "No new bridges to triage.")
    }
}
