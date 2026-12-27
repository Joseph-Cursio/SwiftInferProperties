@testable import SwiftInferCLI
import Testing

/// Results that used to be lost after the stub had reached them, built and run.
///
/// Spawns real `swift build`s; tagged `.subprocess` and placed in batch 3 by the `VerifyPipeline`
/// name.
@Suite("Verify pipeline — results that outlive the run", .tags(.subprocess))
struct VerifyPipelineShrinkCrashTests {

    /// The first trial makes two calls and fails, so the third call is the first of the shrink phase.
    /// The function prints throughout.
    @Test("a counterexample survives a crash while it is being shrunk")
    func crashWhileShrinking() throws {
        let outcome = try VerifyPipelineIntegrationFixture.runStrategistPipeline(
            functionCalls: ["merge"],
            carrier: "Int",
            template: "commutativity",
            preamble: """
            nonisolated(unsafe) var calls = 0
            func merge(_ lhs: Int, _ rhs: Int) -> Int {
                calls += 1
                print("merging")
                precondition(calls < 3)
                return lhs &- rhs
            }
            """
        )
        guard case let .defaultFails(detail) = outcome else {
            Issue.record("expected .defaultFails; got \(outcome)")
            return
        }
        #expect(detail.trial == 0)
        #expect(detail.inputSource == detail.input)
        #expect(detail.shrink == nil)
    }

    @Test("a law that holds is reported when the function leaves its line open")
    func openLineBeforeAPass() throws {
        let outcome = try VerifyPipelineIntegrationFixture.runStrategistPipeline(
            functionCalls: ["merge"],
            carrier: "Int",
            template: "commutativity",
            preamble: #"func merge(_ a: Int, _ b: Int) -> Int { print(".", terminator: ""); return a &+ b }"#
        )
        guard case .bothPass(defaultTrials: 100, _, _) = outcome else {
            Issue.record("expected .bothPass; got \(outcome)")
            return
        }
    }

    @Test("a law that fails is reported, shrunk, when the function leaves its line open")
    func openLineBeforeAFailure() throws {
        let outcome = try VerifyPipelineIntegrationFixture.runStrategistPipeline(
            functionCalls: ["merge"],
            carrier: "Int",
            template: "commutativity",
            preamble: #"func merge(_ a: Int, _ b: Int) -> Int { print(".", terminator: ""); return a &- b }"#
        )
        guard case let .defaultFails(detail) = outcome else {
            Issue.record("expected .defaultFails; got \(outcome)")
            return
        }
        #expect(detail.inputSource == detail.input)
        #expect(detail.shrink != nil)
    }

    /// `involution` prints its result last, right before it shrinks.
    @Test("a boundary counterexample is reported with the values as printed")
    func boundaryCounterexampleValues() throws {
        let outcome = try VerifyPipelineIntegrationFixture.runStrategistPipeline(
            functionCalls: ["negate"],
            carrier: "Int",
            template: "involution",
            preamble: #"func negate(_ x: Int) -> Int { print(".", terminator: ""); return x == .min ? 0 : 0 - x }"#
        )
        guard case let .edgeCaseAdvisory(_, edge) = outcome else {
            Issue.record("expected .edgeCaseAdvisory; got \(outcome)")
            return
        }
        #expect(edge.input == "\(Int.min)")
        #expect(edge.inverse == "0")
    }
}
