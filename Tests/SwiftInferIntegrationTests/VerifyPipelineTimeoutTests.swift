@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// Stubs that hang after their first pass had held, built and run with a short limit.
///
/// Spawns real `swift build`s; tagged `.subprocess` and placed in batch 3 by the `VerifyPipeline`
/// name.
@Suite("Verify pipeline — a run stopped at its time limit", .tags(.subprocess))
struct VerifyPipelineTimeoutTests {

    /// The first pass draws from every `Int`, so it never meets `Int.max` itself.
    @Test("a predicate that never returns on a boundary value keeps its first pass and names the value")
    func predicateHangsOnABoundaryValue() throws {
        let output = try Self.run(.init(
            carrier: "Int", typeShape: nil, template: "predicate", functionCalls: ["isFine"],
            seedHex: VerifyPipelineIntegrationFixture.canonicalSeed, trialBudget: .small,
            preamble: """
            func isFine(_ value: Int) -> Bool {
                while value == .max {}
                return true
            }
            """
        ))
        guard case let .edgePassTimedOut(defaultTrials, timeout) = VerifyResultParser.parse(output),
              case let .edgePass(.calling(_, input)) = timeout.site else {
            Issue.record("expected .edgePassTimedOut with an input; got \(VerifyResultParser.parse(output))")
            return
        }
        #expect(defaultTrials == 100)
        #expect(input == "\(Int.max)")
        #expect(timeout.limit == Self.limit)
    }

    /// No ordinary value is longer than eight, so only C2's doubled input hangs.
    @Test("a companion law that never ends is named, and idempotence's verdict stands")
    func companionHangs() throws {
        let output = try Self.run(.init(
            carrier: "[Int]", typeShape: nil, template: "idempotence", functionCalls: ["dedupe"],
            seedHex: VerifyPipelineIntegrationFixture.canonicalSeed, trialBudget: .small,
            preamble: """
            func dedupe(_ values: [Int]) -> [Int] {
                while values.count > 8 {}
                var seen = Set<Int>()
                return values.filter { seen.insert($0).inserted }
            }
            """,
            dedupeBody: DedupeBody(route: .set)
        ))
        #expect(VerifyResultParser.parse(output) == .edgePassTimedOut(
            defaultTrials: 100, timeout: EdgePassTimeout(site: .companionLaw("C2"), limit: Self.limit)
        ))
        #expect(VerifyResultParser.companionLaws(output) == [CompanionLawOutcome(law: "C1", status: .held)])
    }

    /// Long enough for the first pass on a busy machine.
    private static let limit = 20

    private static func run(_ inputs: StrategistDispatchEmitter.Inputs) throws -> VerifierSubprocess.Output {
        let workdir = try VerifyPipelineIntegrationFixture.makeWorkdir()
        defer { VerifyPipelineIntegrationFixture.cleanUp(workdir) }
        _ = try VerifierWorkdir.synthesize(VerifierWorkdir.Inputs(
            workdir: workdir, userPackage: nil, stubSource: try StrategistDispatchEmitter.emit(inputs)
        ))
        let build = try VerifierSubprocess.runSwiftBuild(workdir: workdir)
        try #require(build.exitCode == 0, "build failed: \(build.stderr)")
        return try VerifierSubprocess.runVerifierBinary(workdir: workdir, timeout: Double(limit))
    }
}
