import Foundation
import Testing

@testable import SwiftInferCLI
@testable import SwiftInferCore

/// What a refutation's report says against what the stub did: which result is which, how the two were
/// compared, and the whole of a value that prints on several lines.
@Suite("Verify report — it says what the stub did")
struct VerifyReportFidelityTests {

    private static func parse(_ stdout: String) throws -> DefaultFailDetail {
        let outcome = VerifyResultParser.parse(.init(exitCode: 1, stdout: stdout, stderr: ""))
        guard case let .defaultFails(detail) = outcome else {
            throw VerifyError.runnerCrashed(reason: "\(outcome)")
        }
        return detail
    }

    /// The report reads FORWARD as `f(input)`. The collision sweep printed `f(f(input))` there.
    @Test("the collision sweep prints one application first, as the default pass does")
    func collisionResultsAreInOrder() {
        let body = StrategistDispatchEmitter.idempotenceCollisionBody()
        #expect(body.contains("VERIFY_DEFAULT_FORWARD: \\(collisionOnce)"))
        #expect(body.contains("VERIFY_DEFAULT_INVERSE: \\(collisionTwice)"))
    }

    // MARK: - The comparison

    private static func report(typeName: String, carrier: String?, dedupe: DedupeBody? = nil) throws -> String {
        var entry = SemanticIndexEntry(
            identityHash: "0xAB", templateName: "idempotence", score: 60, tier: "Likely",
            primaryFunctionName: "tidy(_:)", location: "Tidy.swift:1",
            firstSeenAt: "2026-12-23T00:00:00Z", lastSeenAt: "2026-12-23T00:00:00Z",
            typeName: typeName, carrierTypeName: carrier
        )
        entry.dedupeBody = dedupe
        let bundle = try SwiftInferCommand.Verify.buildStubBundle(entry: entry, budget: .small)
        let report = VerifyResultRenderer.render(
            .defaultFails(trial: 0, input: "1", forwardResult: "2", inverseResult: "3"),
            context: bundle.rendererContext
        )
        #expect(report.contains("isApproximatelyEqual") == bundle.source.contains("isApproximatelyEqual"))
        return report
    }

    /// `Double` on both rows: the first is drawn by the strategist, which compares with `!=`.
    @Test("a one-value report names isApproximatelyEqual only when the stub used it")
    func comparisonMatchesTheStub() throws {
        #expect(try Self.report(typeName: "Tidier", carrier: "Int").hasSuffix("expected = Tidier.tidy(input)"))
        #expect(try Self.report(typeName: "Tidier", carrier: "Double").hasSuffix("expected = Tidier.tidy(input)"))
        #expect(try Self.report(typeName: "Double", carrier: nil).contains("(within Double.isApproximatelyEqual)"))
    }

    @Test("a hash-ordered dedupe is compared, and reported, without order")
    func dedupeIgnoresOrder() throws {
        let report = try Self.report(typeName: "Tidier", carrier: "[Int]", dedupe: DedupeBody(route: .dictionary))
        #expect(report.hasSuffix("expected = Tidier.tidy(input), in any order"), "\(report)")
    }

    // MARK: - Values on several lines

    @Test("a value is read to the next marker, blank lines and carriage returns included")
    func multilineValues() throws {
        let detail = try Self.parse(
            "VERIFY_DEFAULT_RESULT: FAIL\nVERIFY_DEFAULT_TRIAL: 2\nVERIFY_DEFAULT_INPUT: a\n\n b\n"
                + "VERIFY_DEFAULT_FORWARD: a\r\nVERIFY_DEFAULT_INVERSE: c\nd\n"
        )
        #expect(detail.trial == 2)
        #expect(detail.input == "a\n\n b")
        #expect(detail.forwardResult == "a\r")
        #expect(detail.inverseResult == "c\nd")
    }

    /// The shrink phase calls the subject, which may print, and it starts with a marker.
    @Test("what the subject prints while shrinking is not part of a result")
    func shrinkPhaseOutputIsNotAValue() throws {
        let detail = try Self.parse(
            "VERIFY_DEFAULT_RESULT: FAIL\nVERIFY_DEFAULT_TRIAL: 0\nVERIFY_DEFAULT_INPUT: 9\n"
                + "VERIFY_DEFAULT_FORWARD: 1\nVERIFY_DEFAULT_INVERSE: 2\nVERIFY_SHRINK_BEGIN\nlog: trying 4\n"
                + "VERIFY_DEFAULT_SHRUNK: 4\nVERIFY_SHRINK_STEPS: 1\n"
        )
        #expect(detail.inverseResult == "2")
        #expect(detail.shrink == ShrinkTrace(minimal: "4", steps: 1))
    }

    @Test("a count is still read from its own line")
    func countsStayOnOneLine() {
        let outcome = VerifyResultParser.parse(.init(
            exitCode: 0,
            stdout: "VERIFY_DEFAULT_RESULT: PASS\nVERIFY_DEFAULT_TRIALS: 100\nsubject log\n"
                + "VERIFY_EDGE_RESULT: PASS\nVERIFY_EDGE_TRIALS: 50\nVERIFY_EDGE_SAMPLED: 0\n",
            stderr: ""
        ))
        #expect(outcome == .bothPass(defaultTrials: 100, edgeTrials: 50, edgeSampled: 0))
    }
}
