import Foundation
@testable import SwiftInferCLI
import Testing

@Suite("InteractiveTriage — RefactorBridge prompt + readChoice (M7.5c + M8.4.b.1)")
struct InteractiveTriageBridgePromptTests {

    // MARK: - Prompt rendering

    @Test("Prompt collapses to [A/s/n/?] when no proposal is attached")
    func promptOmitsBWhenNoProposal() {
        let line = InteractiveTriage.promptLine(position: 1, total: 1)
        #expect(line == "[1/1] Accept (A) / Skip (s) / Reject (n) / Help (?)")
    }

    @Test("Prompt extends to [A/B/s/n/?] when proposal is attached")
    func promptIncludesBWhenProposalAttached() {
        let line = InteractiveTriage.promptLine(position: 2, total: 5, protocols: ["Semigroup"])
        #expect(line == "[2/5] Accept (A) / B (Semigroup) / Skip (s) / Reject (n) / Help (?)")
    }

    @Test("Help text mentions B only when proposal is attached, and names its protocol")
    func helpTextConditional() {
        let withB = InteractiveTriage.helpText(generatedFolder: "Tests/DemoTests/Generated", protocols: ["Semigroup"])
        let withoutB = InteractiveTriage.helpText(generatedFolder: "Tests/DemoTests/Generated")
        #expect(withB.contains("B — accept Option B (RefactorBridge conformance to Semigroup)"))
        #expect(withB.contains(" Tests/DemoTests/Generated/SwiftInferRefactors/<TypeName>/Semigroup.swift."))
        #expect(withoutB.contains("B —") == false)
    }

    @Test("Help text names the folder that the files of this run go to")
    func helpTextNamesTheFolder() {
        let help = InteractiveTriage.helpText(generatedFolder: "Tests/DemoTests/Generated")
        #expect(help.contains(" Tests/DemoTests/Generated/SwiftInfer/<TemplateName>/<Suite>.swift"))
        #expect(!help.contains(" Tests/Generated"))
    }

    @Test("discover --help doesn't name a folder that no test target builds")
    func commandHelp() {
        let help = SwiftInferCommand.Discover.helpMessage(columns: 10_000)
        #expect(help.contains("SwiftInfer/<TemplateName>/<Suite>.swift in the folder that --output-dir tells of"))
        #expect(!help.contains("Tests/Generated/SwiftInfer"))
    }

    @Test("The help of a run names the folder from the package's root")
    func helpOfARun() throws {
        let root = FileManager.default.temporaryDirectory
        let output = TriageRecordingOutput()
        _ = try InteractiveTriage.run(
            suggestions: [makeIdempotentSuggestion(funcName: "normalize", typeName: "String")],
            existingDecisions: .empty,
            context: InteractiveTriage.Context(
                prompt: TriageRecordingPromptInput(scriptedLines: ["?", "s"]), output: output,
                diagnostics: TriageRecordingDiagnosticOutput(), outputDirectory: root, dryRun: false,
                generatedRoot: root.appendingPathComponent("Tests/DemoTests/Generated")
            )
        )
        #expect(output.lines.contains { $0.contains(" Tests/DemoTests/Generated/SwiftInfer/<TemplateName>") })
    }

    // MARK: - M8.4.b.1 — extended [A/B/B'/s/n/?] prompt

    @Test("Prompt extends to [A/B/B'/s/n/?] when secondary proposal is attached")
    func promptExtendsWithSecondary() {
        let line = InteractiveTriage.promptLine(position: 1, total: 1, protocols: ["Semilattice", "SetAlgebra"])
        #expect(
            line == "[1/1] Accept (A) / B (Semilattice) / B' (SetAlgebra) / Skip (s) / Reject (n) / Help (?)"
        )
    }

    @Test("Help text mentions B' only when there is a secondary proposal")
    func helpTextMentionsBPrimeOnlyWhenSecondaryAvailable() {
        let withBPrime = InteractiveTriage.helpText(generatedFolder: "G", protocols: ["Semilattice", "SetAlgebra"])
        let withoutBPrime = InteractiveTriage.helpText(generatedFolder: "G", protocols: ["Semilattice"])
        #expect(withBPrime.contains("B' — accept the secondary"))
        #expect(withBPrime.contains("to SetAlgebra."))
        #expect(withoutBPrime.contains("B' —") == false)
    }

    @Test("`b'` and `c` both return .conformancePrime when there is a secondary proposal")
    func bPrimeAndCAreEquivalent() {
        let outputBPrime = TriageRecordingOutput()
        let promptBPrime = TriageRecordingPromptInput(scriptedLines: ["b'"])
        let choiceBPrime = InteractiveTriage.readChoice(
            prompt: promptBPrime,
            output: outputBPrime,
            generatedFolder: "G",
            protocols: ["Semilattice", "SetAlgebra"]
        )
        switch choiceBPrime {
        case .conformancePrime: break
        default: Issue.record("expected .conformancePrime for b', got \(choiceBPrime)")
        }

        let outputC = TriageRecordingOutput()
        let promptC = TriageRecordingPromptInput(scriptedLines: ["c"])
        let choiceC = InteractiveTriage.readChoice(
            prompt: promptC,
            output: outputC,
            generatedFolder: "G",
            protocols: ["Semilattice", "SetAlgebra"]
        )
        switch choiceC {
        case .conformancePrime: break
        default: Issue.record("expected .conformancePrime for c, got \(choiceC)")
        }
    }

    @Test("`b'` is rejected when there is no secondary proposal")
    func bPrimeRequiresSecondaryAvailable() {
        let output = TriageRecordingOutput()
        let prompt = TriageRecordingPromptInput(scriptedLines: ["b'", "s"])
        let choice = InteractiveTriage.readChoice(
            prompt: prompt,
            output: output,
            generatedFolder: "G",
            protocols: ["Semilattice"]
        )
        switch choice {
        case .skip: break
        default: Issue.record("expected .skip fallthrough, got \(choice)")
        }
        #expect(output.lines.contains { $0.contains("Unrecognized input 'b''") })
    }

    @Test("`b` is recognized only when there is a proposal")
    func bRequiresProposalAvailable() {
        let outputWithProposal = TriageRecordingOutput()
        let promptWithProposal = TriageRecordingPromptInput(scriptedLines: ["b"])
        let choiceWith = InteractiveTriage.readChoice(
            prompt: promptWithProposal,
            output: outputWithProposal,
            generatedFolder: "G",
            protocols: ["Semilattice"]
        )
        switch choiceWith {
        case .conformance: break
        default: Issue.record("expected .conformance when proposal available, got \(choiceWith)")
        }

        let outputWithout = TriageRecordingOutput()
        let promptWithout = TriageRecordingPromptInput(scriptedLines: ["b", "s"])
        let choiceWithout = InteractiveTriage.readChoice(
            prompt: promptWithout,
            output: outputWithout,
            generatedFolder: "G"
        )
        switch choiceWithout {
        case .skip: break
        default: Issue.record("expected fallthrough to .skip when no proposal, got \(choiceWithout)")
        }
        #expect(outputWithout.lines.contains { $0.contains("Unrecognized input 'b'") })
    }
}
