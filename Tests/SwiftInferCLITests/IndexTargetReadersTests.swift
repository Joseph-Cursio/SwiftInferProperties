import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// #747 — what the readers of an index do with a law that two targets state.
@Suite("Index — reading a law that two targets state")
struct IndexTargetReadersTests {

    private typealias Package = IndexTargetPackage

    @Test("verify takes the target it is told, else the row seen last, and says there are others")
    func lookupChoosesACopy() throws {
        let older = Package.row("0xBC43", "A", at: "/a.swift:1", seen: Package.earlier)
        let newer = Package.row("0xBC43", "B", at: "/b.swift:1")
        let index = IndexStore.Index(updatedAt: Package.earlier, entries: [older, newer])
        let named = try VerifyHarness.lookupSuggestion(hashPrefix: "0xBC", in: index, target: "A")
        #expect(named.entry == older)
        #expect(named.warnings.isEmpty)
        let chosen = try VerifyHarness.lookupSuggestion(hashPrefix: "0xBC", in: index)
        #expect(chosen.entry == newer)
        #expect(chosen.warnings.count == 1)
        #expect(chosen.warnings.first?.hasSuffix("`swift-infer verify --suggestion 0xBC43 --target A`.") == true)
    }

    @Test("a survey runs the row seen last after the others, in a package that can hold both")
    func aSurveyRunsEveryCopy() throws {
        let newer = Package.row("0x01", "A", at: "/a.swift:1")
        let older = Package.row("0x01", "B", at: "/b.swift:1", seen: Package.earlier)
        let other = Package.row("0x02", "A", at: "/a.swift:2")
        #expect(IndexStore.surveyOrder([newer, older, other]) == [older, newer, other])

        let members = [0, 1].map { copy in
            SharedVerifierPackage.Member(
                entry: newer, stubSource: "print(\(copy))\n", userPackage: nil, mode: .algebraic, copy: copy
            )
        }
        #expect(Set(members.map(\.targetName)).count == 2)
        #expect(members[0].targetName == "V01")
    }

    @Test("two targets' rows for one law don't make a cluster, and its first sighting is the earliest")
    func readersCountALawOnce() {
        let copies = ["0x01", "0x02"].flatMap { hash in
            [Package.row(hash, "A", at: "/a.swift:1", seen: Package.earlier), Package.row(hash, "B", at: "/b.swift:1")]
        }
        #expect(RefactorClusterAnalyzer.analyze(copies).isEmpty)
        let accepted = DecisionRecord(
            identityHash: "01",
            template: "idempotence",
            scoreAtDecision: 90,
            tier: .strong,
            decision: .accepted,
            timestamp: ISO8601DateFormatter().date(from: "2026-01-01T01:00:00Z") ?? .distantPast
        )
        let adoption = MetricsRenderer.timeToAdoptionRows(
            decisions: Decisions(records: [accepted]), indexEntries: IndexStore.firstSightings(copies)
        )
        #expect(adoption.map(\.maxSeconds) == [3_600])
    }

    private static func record(
        _ target: String?, _ outcome: SwiftInferCommand.Verify.SurveyOutcome, tier: String = "Strong"
    ) -> SwiftInferCommand.Verify.SurveyRecord {
        SwiftInferCommand.Verify.SurveyRecord(
            identityHash: "0x01", templateName: "idempotence", primaryFunctionName: "normalized(_:)",
            carrier: "Names", outcome: outcome, outcomeDetail: nil, tier: tier,
            counterexample: outcome == .measuredDefaultFails ? "\"A\"" : nil, target: target
        )
    }

    private static func run(_ records: [SwiftInferCommand.Verify.SurveyRecord]) -> RetainedSurveyRun {
        RetainedSurveyRun(
            schemaVersion: RetainedSurveyRun.currentSchemaVersion, label: "run", capturedAt: .distantPast,
            target: "A", subjectRevision: "r", swiftInferVersion: "1", tiersByIdentity: [:], records: records
        )
    }

    @Test("survey-diff sees a change in either target's row")
    func surveyDiffComparesEachTarget() {
        let before = [Self.record("A", .measuredBothPass), Self.record("B", .measuredBothPass)]
        let after = [Self.record("A", .measuredDefaultFails), Self.record("B", .measuredBothPass)]
        let diff = SurveyRunDiff.compare(before: Self.run(before), after: Self.run(after))
        #expect(diff.changed.count == 1)
        #expect(diff.added.isEmpty && diff.removed.isEmpty)
        let swapped = SurveyRunDiff.compare(before: Self.run(before), after: Self.run(before.reversed()))
        #expect(swapped.changed.isEmpty)
    }

    @Test("survey-diff matches a law whose target was renamed, or not recorded")
    func surveyDiffMatchesWithoutATarget() {
        let old = Self.run([Self.record("Old", .measuredBothPass)])
        #expect(SurveyRunDiff.compare(before: old, after: Self.run([Self.record("New", .measuredBothPass)])).isEmpty)
        let renamed = SurveyRunDiff.compare(before: old, after: Self.run([Self.record("New", .measuredDefaultFails)]))
        #expect(renamed.changed.count == 1 && renamed.added.isEmpty && renamed.removed.isEmpty)
        // A run from before records named a target, and one after it with a refutation in A.
        let upgraded = SurveyRunDiff.compare(
            before: Self.run([Self.record(nil, .measuredBothPass)]),
            after: Self.run([Self.record("A", .measuredDefaultFails), Self.record("B", .measuredBothPass)])
        )
        #expect(upgraded.changed.isEmpty && upgraded.removed.isEmpty)
        #expect(upgraded.added.map(\.target) == ["A"])
    }

    @Test("survey-diff names the target of a law that several state, and of no other")
    func surveyDiffNamesTheTarget() {
        func rendered(_ before: RetainedSurveyRun, _ after: RetainedSurveyRun) -> String {
            SurveyRunDiffRenderer.render(
                SurveyRunDiff.compare(before: before, after: after), before: before, after: after
            )
        }
        let first = [Self.record("A", .measuredBothPass), Self.record("B", .measuredDefaultFails)]
        let second = [Self.record("A", .measuredDefaultFails), Self.record("B", .measuredBothPass)]
        let swapped = rendered(Self.run(first), Self.run(second))
        #expect(swapped.contains("idempotence  (A)  [Proven → Refuted]"), "\(swapped)")
        #expect(swapped.contains("idempotence  (B)  [Refuted → Proven]"), "\(swapped)")
        #expect(rendered(Self.run([first[0]]), Self.run(first)).contains("idempotence  (B)  [Refuted]"))
        #expect(rendered(Self.run([first[0]]), Self.run([second[0]])).contains("idempotence  [Proven → Refuted]"))
    }

    @Test("the evidence kept is about the row seen last, though a decline is recorded before any row runs")
    func recordsAreKeptInSurveyOrder() {
        let current = Package.row("0x01", "A", at: "/a.swift:1")
        let older = Package.row("0x01", "B", at: "/b.swift:1", seen: Package.earlier)
        let collected = [Self.record("A", .architecturalCoveragePending), Self.record("B", .measuredBothPass)]
        let kept = SwiftInferCommand.Verify.inOrder(of: IndexStore.surveyOrder([current, older]), collected)
        #expect(kept.map(\.target) == ["B", "A"])
    }

    @Test("prove-then-show ranks each target's row by its own tier, and names the target")
    func proveThenShowTellsTargetsApart() {
        let report = ProveThenShowRenderer.render(
            [Self.record("A", .measuredDefaultFails), Self.record("B", .measuredBothPass, tier: "Possible")],
            tiers: ["0x01": .possible]
        )
        #expect(report.contains("EXPECTED TO HOLD, AND DOES NOT"), "\(report)")
        #expect(report.contains("normalized(_:)  (A)"), "\(report)")
        #expect(report.contains("normalized(_:)  (B)"), "\(report)")
        #expect(!ProveThenShowRenderer.render([Self.record("A", .measuredBothPass)]).contains("(A)"))
    }

    @Test("replay counts one counterexample, with a line for each target it was run in")
    func replayCountsALawOnce() {
        let report = ReplayReport(lines: [
            ReplayReport.Line(identityHash: "01", template: "t", status: .stillFailing, detail: nil, target: "A"),
            ReplayReport.Line(identityHash: "01", template: "t", status: .nowHolds, detail: nil, target: "B"),
        ])
        #expect(report.render().contains("1 recorded counterexample(s)"))
        #expect(report.render().contains("✗ 01 [t] (A)"))
        #expect(report.render().contains("✓ 01 [t] (B)"))
        #expect(report.hasRegressions)
    }

    /// What docc says of a pass recorded for `verified`'s body, with B's row seen last.
    private static func doccNote(bodies: (a: String, b: String), verified: String, now: String) throws -> String {
        let index = IndexStore.Index(updatedAt: Package.earlier, entries: [
            Package.row("0x01", "A", at: "/a.swift:1", body: bodies.a, seen: Package.earlier),
            Package.row("0x01", "B", at: "/b.swift:1", body: bodies.b),
        ])
        let pass = VerifyEvidence(
            identityHash: "01", template: "idempotence", outcome: .measuredBothPass, detail: nil,
            capturedAt: .distantPast, swiftInferVersion: "1", subjectFingerprint: verified
        )
        let gate = DoccPageBuilder.gate(
            VerifyEvidenceLog(records: [pass]), index: index, currentFingerprints: ["01": now]
        )
        #expect(gate.verified.isEmpty)
        let withheld = DoccPageBuilder.withheld(in: index, notes: gate.stale)
        #expect(withheld.count == 1)
        return try #require(withheld.first).line
    }

    @Test("docc says once that the pass was for the other target's code, unless its own was edited")
    func doccNamesTheTargetThatPassed() throws {
        let otherTarget = try Self.doccNote(bodies: ("F-A", "F-B"), verified: "F-A", now: "F-B")
        #expect(otherTarget.contains("the last pass was for A"), "\(otherTarget)")
        for bodies in [("F-A", "F-B"), ("F-B", "F-B")] {
            let edited = try Self.doccNote(bodies: bodies, verified: "F-B", now: "F-EDITED")
            #expect(edited.contains("a DIFFERENT version of this function's body"), "\(edited)")
        }
    }
}
