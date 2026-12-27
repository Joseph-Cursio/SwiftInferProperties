@testable import SwiftInferCLI
import Testing

/// Which input a crashing predicate is reported with, built and run.
///
/// Spawns real `swift build`s; tagged `.subprocess` and placed in batch 3 by the `VerifyPipeline`
/// name.
@Suite("Verify pipeline — the input a crash is reported with", .tags(.subprocess))
struct VerifyPipelineTrapInputTests {

    /// One draw in seven traps, so the trap comes after draws that returned.
    @Test("a crash in the ordinary pass names the input that crashed")
    func ordinaryPassNamesTheCrashingInput() throws {
        let outcome = try VerifyPipelineIntegrationFixture.runStrategistPipeline(
            functionCalls: ["isFine"],
            carrier: "Int",
            template: "predicate",
            preamble: "func isFine(_ x: Int) -> Bool { precondition(!x.isMultiple(of: 7)); return true }"
        )
        guard case let .defaultFails(detail) = outcome else {
            Issue.record("expected .defaultFails; got \(outcome)")
            return
        }
        let input = try #require(Int(detail.input))
        #expect(input.isMultiple(of: 7), "trial \(detail.trial) is reported with \(input), which does not crash")
        #expect(detail.trial > 0)
    }

    /// The subject leaves a line open before every marker.
    @Test("a predicate that prints without ending the line is read correctly")
    func openLinesDoNotHideTheMarkers() throws {
        let outcome = try VerifyPipelineIntegrationFixture.runStrategistPipeline(
            functionCalls: ["isFine"],
            carrier: "Int",
            template: "predicate",
            preamble: #"func isFine(_ x: Int) -> Bool { print(".", terminator: ""); return x < x + 1 }"#
        )
        guard case let .edgePassTrapped(defaultTrials, trap) = outcome, case let .calling(_, input) = trap.site else {
            Issue.record("expected .edgePassTrapped with an input; got \(outcome)")
            return
        }
        #expect(defaultTrials == 100)
        #expect(input == "\(Int.max)")
    }

    /// `"a\n- b"` is one of `String`'s boundary values, and it prints over two lines. The predicate
    /// prints too, just before it crashes.
    @Test("a crash on a multi-line boundary value names the whole value and nothing else")
    func boundaryPassNamesAMultiLineInput() throws {
        let outcome = try VerifyPipelineIntegrationFixture.runStrategistPipeline(inputs: .init(
            carrier: "String", typeShape: nil, template: "predicate", functionCalls: ["isFine"],
            seedHex: VerifyPipelineIntegrationFixture.canonicalSeed, trialBudget: .small,
            preamble: """
            nonisolated(unsafe) var calls = 0
            func isFine(_ text: String) -> Bool {
                calls += 1
                if calls > 100, text.contains("\\n-") { print("noise"); fatalError("dash") }
                return true
            }
            """,
            parameterCount: 1, parameterTypeNames: ["String"]
        ))
        guard case let .edgePassTrapped(_, trap) = outcome else {
            Issue.record("expected .edgePassTrapped; got \(outcome)")
            return
        }
        guard case let .calling(_, input) = trap.site else {
            Issue.record("expected the crashing input; got \(trap.site)")
            return
        }
        #expect(input == "a\n- b")
        #expect(trap.runtimeMessage?.contains("dash") == true)
    }
}
