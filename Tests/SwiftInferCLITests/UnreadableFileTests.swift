import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #833: a command that adds to a file in `.swiftinfer/` reads it first. When it can't, because of a merge
/// conflict for example, it leaves the file alone, rather than write what it added in place of everything.
@Suite("Files that can't be read are never written over")
final class UnreadableFileTests {

    private static let conflict = Data("{ \"records\" : [\n<<<<<<< HEAD\n=======\n>>>>>>> main\n] }\n".utf8)

    private let now = Date(timeIntervalSince1970: 1_779_012_000)
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("UnreadableFile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".swiftinfer"), withIntermediateDirectories: true
        )
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func path(_ name: String) -> URL { root.appendingPathComponent(".swiftinfer/\(name)") }

    /// Runs `write` with the file unreadable, and expects the file as it was.
    private func expectLeftAlone(_ name: String, _ write: () throws -> Void) throws {
        try Self.conflict.write(to: path(name))
        try write()
        #expect(try Data(contentsOf: path(name)) == Self.conflict)
    }

    // MARK: - Decisions: the command stops

    @Test("discover --interactive stops before the first question")
    func interactive() throws {
        try expectLeftAlone("decisions.json") {
            let output = TriageRecordingOutput()
            let error = #expect(throws: (any Error).self) {
                try SwiftInferCommand.Discover.runInteractive(
                    suggestions: [makeIdempotentSuggestion(funcName: "normalize", typeName: "String")],
                    packageRoot: self.root,
                    context: makeTriageContext(
                        prompt: TriageRecordingPromptInput(scriptedLines: ["n"]), output: output,
                        outputDirectory: self.root
                    )
                )
            }
            #expect(output.lines.isEmpty)
            #expect(error.map { "\($0)" }?.contains("decisions at \(path("decisions.json").path)") == true)
        }
    }

    @Test("discover --interactive --dry-run only warns, as it writes nothing")
    func interactiveDryRun() throws {
        try expectLeftAlone("decisions.json") {
            let diagnostics = TriageRecordingDiagnosticOutput()
            try SwiftInferCommand.Discover.runInteractive(
                suggestions: [makeIdempotentSuggestion(funcName: "normalize", typeName: "String")],
                packageRoot: root,
                context: makeTriageContext(
                    prompt: TriageRecordingPromptInput(scriptedLines: ["n"]), diagnostics: diagnostics,
                    outputDirectory: root, dryRun: true
                )
            )
            #expect(diagnostics.lines.contains { $0.hasPrefix("warning: could not parse decisions at") })
        }
    }

    @Test("discover-interaction --interactive stops before the first question")
    func interactionInteractive() throws {
        try expectLeftAlone("interaction-decisions.json") {
            let output = TriageRecordingOutput()
            #expect(throws: (any Error).self) {
                try InteractionInteractiveTriage.run(
                    suggestions: [self.invariant], packageRoot: self.root,
                    inputs: InteractionInteractiveTriage.Inputs(
                        prompt: TriageRecordingPromptInput(scriptedLines: ["a"]), output: output,
                        diagnostics: TriageRecordingDiagnosticOutput(), dryRun: false, now: self.now
                    )
                )
            }
            #expect(output.lines.isEmpty)
        }
    }

    @Test("a triage of bridges stops before the first question")
    func bridgeInteractive() throws {
        try expectLeftAlone("interaction-decisions.json") {
            let output = TriageRecordingOutput()
            #expect(throws: (any Error).self) {
                try InteractionBridgeInteractiveTriage.run(
                    bridges: [self.bridge], packageRoot: self.root,
                    inputs: InteractionBridgeInteractiveTriage.Inputs(
                        prompt: TriageRecordingPromptInput(scriptedLines: ["a"]), output: output,
                        diagnostics: TriageRecordingDiagnosticOutput(), dryRun: false, now: self.now
                    )
                )
            }
            #expect(output.lines.isEmpty)
        }
    }

    @Test("accept-bridge stops")
    func acceptBridge() throws {
        try expectLeftAlone("interaction-decisions.json") {
            #expect(throws: (any Error).self) {
                try SwiftInferCommand.AcceptBridge.runWithBridges(
                    bridges: [self.bridge], directory: self.root,
                    request: AcceptBridgeRequest(
                        identity: self.bridge.identity.normalized, decisionRaw: "rejected"
                    ),
                    output: TriageRecordingOutput(), diagnostics: TriageRecordingDiagnosticOutput(), now: self.now
                )
            }
        }
    }

    // MARK: - What was measured: a warning, as the command has done its work

    @Test("verify warns, and doesn't fail")
    func verifyEvidence() throws {
        let evidence = VerifyEvidence(
            identityHash: "AAA1111111111111", template: "idempotence", outcome: .measuredBothPass,
            detail: nil, capturedAt: now, swiftInferVersion: "1"
        )
        try expectLeftAlone("verify-evidence.json") {
            for warnings in [
                VerifyEvidenceRecorder.record(evidence, packageRoot: root),
                VerifyEvidenceRecorder.recordBatch([evidence], packageRoot: root),
            ] {
                #expect(warnings.count == 1)
                #expect(warnings.first?.hasPrefix("could not parse verify-evidence at") == true)
                #expect(warnings.first?.contains("The file is left as it is") == true)
            }
        }
    }

    @Test("the corpus of counterexamples stays")
    func corpus() throws {
        try expectLeftAlone("verify-corpus.json") {
            let warnings = VerifyCorpusStore.record(
                VerifyCorpusEntry(
                    identityHash: "AAA1111111111111", template: "idempotence", counterexample: "1",
                    shrunkCounterexample: nil, seed: "0", capturedAt: now, swiftInferVersion: "1"
                ),
                packageRoot: root
            )
            #expect(warnings.count == 1)
        }
    }

    @Test("accept-check warns, and doesn't fail")
    func acceptCheck() throws {
        try expectLeftAlone("post-acceptance-outcomes.json") {
            let warnings = SwiftInferCommand.AcceptCheck.persist(
                record: DecisionRecord(
                    identityHash: "AAA1111111111111", template: "idempotence", scoreAtDecision: 70,
                    tier: .likely, decision: .accepted, timestamp: now
                ),
                outcome: (.stillPasses, nil), packageRoot: root, now: now
            )
            #expect(warnings.count == 1)
        }
    }

    @Test("accept-check-interaction warns, and doesn't fail")
    func acceptCheckInteraction() throws {
        let sources = root.appendingPathComponent("Sources/Demo")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try Data("struct Empty {}\n".utf8).write(to: sources.appendingPathComponent("Demo.swift"))
        try expectLeftAlone("interaction-post-acceptance-outcomes.json") {
            let diagnostics = TriageRecordingDiagnosticOutput()
            try SwiftInferCommand.AcceptCheckInteraction.run(
                target: "Demo", workingDirectory: root, directory: sources,
                output: TriageRecordingOutput(), diagnostics: diagnostics, now: now
            )
            #expect(diagnostics.lines.count == 1)
        }
    }

    // MARK: - The index

    @Test("index stops, as its rows of other targets and their dates can't be built again")
    func index() throws {
        let package = try IndexTargetPackage(["Demo": ["Demo.swift": "struct Empty {}\n"]])
        let path = IndexStore.defaultPath(for: package.root)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.conflict.write(to: path)
        #expect(throws: (any Error).self) { try package.index("Demo") }
        #expect(try Data(contentsOf: path) == Self.conflict)
    }

    @Test("verify stops too, when its index is out of date and can't be read")
    func reindexInVerify() throws {
        let package = try IndexTargetPackage(["Demo": ["Demo.swift": "struct Empty {}\n"]])
        let path = IndexStore.defaultPath(for: package.root)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.conflict.write(to: path)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: path.path)
        #expect(throws: UnreadableFileError.self) {
            try SwiftInferCommand.Verify.reindexIfNeeded(
                packageRoot: package.root, explicitIndexPath: nil, diagnostics: TriageRecordingDiagnosticOutput()
            )
        }
        #expect(try Data(contentsOf: path) == Self.conflict)
    }

    @Test("the file of Sendable conformances isn't replaced by one for the new test alone")
    func sendableShims() throws {
        var context = makeTriageContext(
            prompt: TriageRecordingPromptInput(scriptedLines: []), outputDirectory: root
        )
        context.testVisibleTypeNames = ["Rec"]
        let url = SendableShim.fileURL(generatedRoot: context.generatedRoot)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Not UTF-8.
        let latin = Data([0x2F, 0x2F, 0xE9, 0x0A])
        try latin.write(to: url)
        #expect(throws: (any Error).self) {
            try InteractiveTriage.writeSendableShims(for: ["Rec"], context: context)
        }
        #expect(try Data(contentsOf: url) == latin)
    }

    // MARK: - Fixtures

    private var invariant: InteractionInvariantSuggestion {
        InteractionInvariantSuggestion(
            identity: SuggestionIdentity(canonicalInput: "p"), family: .conservation,
            reducerQualifiedName: "Inbox.reduce", reducerLocation: "F.swift:1", stateTypeName: "State",
            actionTypeName: "Action", predicate: "p", score: 30, tier: .possible,
            whySuggested: [], whyMightBeWrong: [], firstSeenAt: now
        )
    }

    private var bridge: BridgeSuggestion {
        BridgeSuggestion(
            identity: SuggestionIdentity(canonicalInput: "bridge"), reducerQualifiedName: "Inbox.reduce",
            stateTypeName: "State",
            peers: [PeerProposal(family: .conservation, kitProtocolName: "P", invariants: [invariant])],
            firstSeenAt: now
        )
    }
}
