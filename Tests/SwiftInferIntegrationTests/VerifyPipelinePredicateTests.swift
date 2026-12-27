@testable import SwiftInferCLI
import Testing

/// The boundary pass of a multi-argument `predicate` law, built and run (#752).
///
/// It used to draw ordinary values again and report them as clean boundary trials. Spawns real
/// `swift build`s; tagged `.subprocess` and placed in batch 3 by the `VerifyPipeline` name.
@Suite("Verify pipeline — a two-argument predicate at its boundaries", .tags(.subprocess))
struct VerifyPipelinePredicateTests {

    private static func run(_ preamble: String) throws -> VerifyOutcome {
        try VerifyPipelineIntegrationFixture.runStrategistPipeline(
            inputs: StrategistDispatchEmitter.Inputs(
                carrier: "Int",
                typeShape: nil,
                template: "predicate",
                functionCalls: ["isNear"],
                seedHex: VerifyPipelineIntegrationFixture.canonicalSeed,
                trialBudget: .small,
                preamble: preamble,
                parameterCount: 2,
                parameterTypeNames: ["Int", "String"]
            )
        )
    }

    @Test("a predicate that returns everywhere passes at the boundaries too")
    func totalPredicatePasses() throws {
        let outcome = try Self.run("func isNear(_ x: Int, _ name: String) -> Bool { x > 0 && !name.isEmpty }")
        guard case let .bothPass(defaultTrials, edgeTrials, _) = outcome else {
            Issue.record("expected .bothPass; got \(outcome)")
            return
        }
        #expect(defaultTrials > 0)
        #expect(edgeTrials > 0)
    }

    /// `x + 1` traps only at `Int.max`, which 100 ordinary draws don't reach. So a trap shows the
    /// second pass drew it. The first pass's verdict survives, with the crash and its input beside it.
    @Test("a predicate that traps at Int.max is reported with that input")
    func boundaryTrapIsReached() throws {
        let outcome = try Self.run("func isNear(_ x: Int, _ name: String) -> Bool { x + 1 > name.count }")
        guard case let .edgePassTrapped(defaultTrials, trap) = outcome, case let .calling(_, input) = trap.site else {
            Issue.record("expected .edgePassTrapped with an input; got \(outcome)")
            return
        }
        #expect(defaultTrials > 0)
        #expect(input.hasPrefix("(\(Int.max), "), "got \(input)")
    }
}
