import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #834: an answer is in the decisions file before the next question is asked, so Ctrl+C at a later one,
/// or an error there, doesn't lose it.
@Suite("Interactive answers are saved one by one")
final class AnswersAreSavedTests {

    /// Runs `atLaterPrompt` when the second question is asked, as the person at the keyboard would.
    private struct Prompt: PromptInput {
        let scripted: TriageRecordingPromptInput
        let asked = Counter()
        let atLaterPrompt: @Sendable () -> Void

        init(_ lines: [String], atLaterPrompt: @escaping @Sendable () -> Void) {
            scripted = TriageRecordingPromptInput(scriptedLines: lines)
            self.atLaterPrompt = atLaterPrompt
        }

        func readLine() -> String? {
            asked.count += 1
            if asked.count == 2 { atLaterPrompt() }
            return scripted.readLine()
        }
    }

    private final class Counter: @unchecked Sendable {
        var count = 0
    }

    /// What the decisions file held when the second question was asked.
    private final class Seen<Answer>: @unchecked Sendable {
        var answers: [Answer]?
    }

    private let now = Date(timeIntervalSince1970: 1_779_012_000)
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AnswersAreSaved-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func path(_ name: String) -> URL { root.appendingPathComponent(".swiftinfer/\(name)") }

    private func discover(_ prompt: any PromptInput, dryRun: Bool = false) throws {
        try SwiftInferCommand.Discover.runInteractive(
            suggestions: [
                makeIdempotentSuggestion(funcName: "normalize", typeName: "String"),
                makeIdempotentSuggestion(funcName: "flatten", typeName: "String"),
            ],
            packageRoot: root,
            context: makeTriageContext(prompt: prompt, outputDirectory: root, dryRun: dryRun)
        )
    }

    private func decisions() throws -> [Decision] {
        try JSONArtifactStore<Decisions>.readable(at: path("decisions.json")).records.map(\.decision)
    }

    @Test("discover: the first answer is in the file when the second question is asked")
    func discoverSaves() throws {
        let (file, seen) = (path("decisions.json"), Seen<Decision>())
        try discover(Prompt(["n", "s"]) {
            seen.answers = try? JSONArtifactStore<Decisions>.readable(at: file).records.map(\.decision)
        })
        #expect(seen.answers == [.rejected])
        #expect(try Set(decisions()) == [.rejected, .skipped])
    }

    @Test("discover: an error at a later answer doesn't lose the earlier ones")
    func laterError() throws {
        // A plain file where the folder of generated tests goes.
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Tests"), withIntermediateDirectories: true
        )
        try Data().write(to: root.appendingPathComponent("Tests/Generated"))
        #expect(throws: (any Error).self) { try self.discover(Prompt(["n", "a"]) { /* nothing */ }) }
        #expect(try decisions() == [.rejected])
    }

    @Test("discover --dry-run: nothing is saved on the way")
    func dryRun() throws {
        let (file, seen) = (path("decisions.json"), Seen<Decision>())
        let prompt = Prompt(["n", "a"]) {
            seen.answers = try? JSONArtifactStore<Decisions>.readable(at: file).records.map(\.decision)
        }
        try discover(prompt, dryRun: true)
        #expect(seen.answers?.isEmpty == true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("discover: a file that became unreadable during the questions is left as it is")
    func brokenMeanwhile() throws {
        let (file, conflict) = (path("decisions.json"), Data("<<<<<<< HEAD\n".utf8))
        #expect(throws: UnreadableFileError.self) {
            try self.discover(Prompt(["n", "s"]) { try? conflict.write(to: file) })
        }
        #expect(try Data(contentsOf: file) == conflict)
    }

    @Test("discover: a decision somebody else added meanwhile stays")
    func addedMeanwhile() throws {
        let file = path("decisions.json")
        let other = DecisionRecord(
            identityHash: "AAA1111111111111", template: "idempotence", scoreAtDecision: 70,
            tier: .likely, decision: .accepted, timestamp: now
        )
        try discover(Prompt(["n", "s"]) { try? DecisionsLoader.record([other], at: file) })
        #expect(try Set(decisions()) == [.accepted, .rejected, .skipped])
    }

    @Test("discover-interaction: the first answer is in the file when the second question is asked", arguments: [
        true, false
    ])
    func interactionSaves(dryRun: Bool) throws {
        let (file, seen) = (path("interaction-decisions.json"), Seen<InteractionDecision>())
        try InteractionInteractiveTriage.run(
            suggestions: [invariant("p"), invariant("q")], packageRoot: root,
            inputs: InteractionInteractiveTriage.Inputs(
                prompt: Prompt(["n", "a"]) {
                    seen.answers = try? JSONArtifactStore<InteractionDecisions>.readable(at: file)
                        .records.map(\.decision)
                },
                output: TriageRecordingOutput(), diagnostics: TriageRecordingDiagnosticOutput(),
                dryRun: dryRun, now: now
            )
        )
        #expect(seen.answers == (dryRun ? [] : [.rejected]))
        #expect(FileManager.default.fileExists(atPath: file.path) == !dryRun)
    }

    @Test("bridges: the first answer is in the file when the second question is asked", arguments: [true, false])
    func bridgeSaves(dryRun: Bool) throws {
        let (file, seen) = (path("interaction-decisions.json"), Seen<InteractionDecision>())
        try InteractionBridgeInteractiveTriage.run(
            bridges: [bridge("p"), bridge("q")], packageRoot: root,
            inputs: InteractionBridgeInteractiveTriage.Inputs(
                prompt: Prompt(["a", "s"]) {
                    seen.answers = try? JSONArtifactStore<InteractionDecisions>.readable(at: file)
                        .records.map(\.decision)
                },
                output: TriageRecordingOutput(), diagnostics: TriageRecordingDiagnosticOutput(),
                dryRun: dryRun, now: now
            )
        )
        #expect(seen.answers == (dryRun ? [] : [.acceptedAsConformance]))
        #expect(FileManager.default.fileExists(atPath: file.path) == !dryRun)
    }

    @Test("bridges: an answer that couldn't be saved isn't reported as recorded")
    func bridgeBrokenMeanwhile() throws {
        let (file, conflict) = (path("interaction-decisions.json"), Data("<<<<<<< HEAD\n".utf8))
        let output = TriageRecordingOutput()
        #expect(throws: UnreadableFileError.self) {
            try InteractionBridgeInteractiveTriage.run(
                bridges: [self.bridge("p"), self.bridge("q")], packageRoot: self.root,
                inputs: InteractionBridgeInteractiveTriage.Inputs(
                    prompt: Prompt(["a", "n"]) { try? conflict.write(to: file) }, output: output,
                    diagnostics: TriageRecordingDiagnosticOutput(), dryRun: false, now: self.now
                )
            )
        }
        #expect(output.text.contains("Recorded acceptedAsConformance for all 1 peers."))
        #expect(!output.text.contains("Recorded rejected"))
        #expect(try Data(contentsOf: file) == conflict)
    }

    // MARK: - Fixtures

    private func invariant(_ predicate: String) -> InteractionInvariantSuggestion {
        InteractionInvariantSuggestion(
            identity: SuggestionIdentity(canonicalInput: predicate), family: .conservation,
            reducerQualifiedName: "Inbox.reduce", reducerLocation: "F.swift:1", stateTypeName: "State",
            actionTypeName: "Action", predicate: predicate, score: 30, tier: .possible,
            whySuggested: [], whyMightBeWrong: [], firstSeenAt: now
        )
    }

    private func bridge(_ predicate: String) -> BridgeSuggestion {
        BridgeSuggestion(
            identity: SuggestionIdentity(canonicalInput: "bridge \(predicate)"),
            reducerQualifiedName: "Inbox.reduce", stateTypeName: "State",
            peers: [
                PeerProposal(family: .conservation, kitProtocolName: "P", invariants: [invariant(predicate)])
            ],
            firstSeenAt: now
        )
    }
}
