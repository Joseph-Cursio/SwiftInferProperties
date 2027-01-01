@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// V1.143.B — pure replay-report tests. The subprocess re-verify path is
/// exercised by the integration suite; here we pin the classification, the
/// CI-gate predicate, and the rendered summary.
@Suite("Verify replay report — V1.143.B")
struct VerifyReplayTests {

    @Test("outcome → status mapping")
    func statusMapping() {
        #expect(ReplayReport.status(for: .measuredDefaultFails) == .stillFailing)
        #expect(ReplayReport.status(for: .measuredBothPass) == .nowHolds)
        #expect(ReplayReport.status(for: .measuredEdgeCaseAdvisory) == .nowHolds)
        #expect(ReplayReport.status(for: .measuredError) == .inconclusive)
        #expect(ReplayReport.status(for: .architecturalCoveragePending) == .inconclusive)
    }

    private func line(_ id: String, _ status: ReplayReport.Status) -> ReplayReport.Line {
        ReplayReport.Line(identityHash: id, template: "idempotence", status: status, detail: nil)
    }

    @Test("the gate fails while any recorded counterexample still fails")
    func gatePredicate() {
        let clean = ReplayReport(lines: [line("A", .nowHolds), line("B", .skipped)])
        #expect(clean.failsGate == false)

        let regressed = ReplayReport(lines: [line("A", .nowHolds), line("B", .stillFailing)])
        #expect(regressed.failsGate)
        #expect(regressed.count(.stillFailing) == 1)
        #expect(regressed.count(.nowHolds) == 1)
    }

    /// #880 — code that no longer compiles gives no verdict, and used to leave the gate green.
    @Test("one that could not be run fails the gate too, and the summary says why")
    func inconclusiveFailsTheGate() {
        let unknown = ReplayReport(lines: [line("A", .nowHolds), line("B", .inconclusive)])
        #expect(unknown.failsGate)
        #expect(unknown.render().contains("An inconclusive one fails the check"))
        #expect(!ReplayReport(lines: [line("A", .stillFailing)]).render().contains("An inconclusive one"))
    }

    /// The first run after an update of the tool can need a new index, and a build server's log is
    /// where the reader learns it.
    @Test("a row from an older index says how to get a newer one")
    func staleRowNamesTheRemedy() {
        let stale = ReplayReport.Line(
            identityHash: "A", template: "round-trip", status: .inconclusive,
            detail: "stale-index-entry: round-trip — it does not record which type declares 'decode(_:)'",
            target: "Core"
        )
        #expect(ReplayReport(lines: [stale]).render().contains("\n    swift-infer index --target Core\n"))
        #expect(!ReplayReport(lines: [line("A", .inconclusive)]).render().contains("swift-infer index"))
    }

    /// Its counterexample proves that verify can run it, so a survey's reason not to doesn't apply.
    @Test("a row that a survey leaves out is run")
    func blockedRowIsReplayed() {
        let entry = SemanticIndexEntry(
            identityHash: "0xAC62B43C7E943E95", templateName: "round-trip", score: 50, tier: "Likely",
            primaryFunctionName: "encode(_:)", location: "Sources/Toy/Toy.swift:2",
            firstSeenAt: "2027-01-01T00:00:00Z", lastSeenAt: "2027-01-01T00:00:00Z",
            structuralBlocker: StructuralBlocker.crossTypePairReason
        )
        let replayed = SwiftInferCommand.Verify.replayable(entry)
        #expect(replayed.structuralBlocker == nil)
        #expect(replayed.identityHash == entry.identityHash)
    }

    @Test("render summarizes counts and one line per entry with status glyphs")
    func renderSummary() {
        let report = ReplayReport(lines: [
            line("AAAA", .nowHolds),
            line("BBBB", .stillFailing),
            line("CCCC", .skipped),
        ])
        let rendered = report.render()
        #expect(rendered.contains("3 recorded counterexample(s)"))
        #expect(rendered.contains("now holds: 1"))
        #expect(rendered.contains("still failing: 1"))
        #expect(rendered.contains("skipped: 1"))
        #expect(rendered.contains("✓ AAAA"))
        #expect(rendered.contains("✗ BBBB"))
        #expect(rendered.contains("– CCCC"))
    }
}
