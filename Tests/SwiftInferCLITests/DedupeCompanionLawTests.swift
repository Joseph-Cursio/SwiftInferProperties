import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import SwiftInferTemplates
import Testing

/// #711 — the companion-law channel's pieces, without a build: the emitted text, the parser,
/// scoring, accept-check and the rendering. `VerifyPipelineDedupeCountLawsTests` builds and runs it.
@Suite("Verify — #671's count laws as companions")
struct DedupeCompanionLawTests {

    private static func stub(_ body: DedupeBody?) throws -> String {
        try StrategistDispatchEmitter.emit(
            StrategistDispatchEmitter.Inputs(
                carrier: "[Int]", typeShape: nil, template: "idempotence", functionCalls: ["E.dedupe"],
                seedHex: .init(stateA: 1, stateB: 2, stateC: 3, stateD: 4), trialBudget: .small,
                dedupeBody: body
            )
        )
    }

    private static func output(_ stdout: String, exit: Int32 = 0) -> VerifierSubprocess.Output {
        VerifierSubprocess.Output(exitCode: exit, stdout: stdout, stderr: "")
    }

    // MARK: - Emission

    /// #753: after the edge pass, a boundary value that failed or crashed ended the run before them.
    @Test("the companions run between idempotence's two passes, on their own stream, never exiting")
    func emittedBetweenThePassesOnOwnStream() throws {
        let text = try Self.stub(DedupeBody(route: .set))
        let held = try #require(text.range(of: "print(\"VERIFY_DEFAULT_RESULT: PASS\")"))
        let begin = try #require(text.range(of: "print(\"VERIFY_DEFAULT_LAW_C1_BEGIN\")"))
        let edgePass = try #require(text.range(of: "// --- Pass 2: curated boundary values"))
        #expect(held.upperBound < begin.lowerBound, "after the default pass's verdict")
        try #require(begin.upperBound < edgePass.lowerBound, "before anything a boundary value can end")
        #expect(text.components(separatedBy: "VERIFY_DEFAULT_LAW_C1_BEGIN").count == 2, "once, not per pass")
        #expect(!text.contains("VERIFY_EDGE_LAW_"), "never inside the edge pass")
        #expect(text.contains("var companionRng = Xoshiro(seed: seedTuple)"))
        let companions = String(text[begin.lowerBound ..< edgePass.lowerBound])
        #expect(!companions.contains("exit("), "a companion never decides the exit code")
        #expect(companions.contains("if doubled != once {"), "keep-first: C2 as equality")
    }

    /// A subject that logs would otherwise write into the value the marker before it opened.
    @Test("no companion calls the subject once it has started printing a refutation")
    func subjectIsNotCalledBetweenMarkers() throws {
        let lines = try Self.stub(DedupeBody(route: .set)).components(separatedBy: "\n")
        let printed = lines.filter { $0.contains("print(\"VERIFY_DEFAULT_LAW_") }
        #expect(printed.count == 12)
        #expect(lines.last { $0.contains("VERIFY_DEFAULT_LAW") }?.contains(VerifyResultParser.companionLawsEnd) == true)
        #expect(!printed.contains { $0.contains("applyOnce") }, "\(printed)")
    }

    @Test("a value on several lines stays on the companion's one line")
    func multilineValueIsOneLine() {
        let law = CompanionLawOutcome(law: "C1", status: .failed, trial: 0, input: "[a\nb]", output: "[]")
        #expect(law.rendered.hasSuffix(#"input [a\nb], output []"#), "\(law.rendered)")
    }

    @Test("the dictionary route's C2 compares counts; a row with no route emits no companions")
    func routeShapesTheLaws() throws {
        #expect(try Self.stub(DedupeBody(route: .dictionary)).contains("if doubled.count != once.count {"))
        #expect(try !Self.stub(nil).contains("VERIFY_DEFAULT_LAW_"))
    }

    @Test("a row with no route emits exactly what it did before the companions existed")
    func noRouteIsUnchanged() throws {
        let plain = try Self.stub(nil)
        #expect(!plain.contains("companionRng"))
        #expect(!plain.contains("\n\n\n"))
        #expect(plain.contains("if onceResult != twiceResult {"))
        #expect(plain.contains("if collisionTwice != collisionOnce {"))
    }

    // MARK: - Parsing

    @Test("held, failed with its detail, trapped, and not run are four different readings")
    func parsesEachStatus() {
        let laws = VerifyResultParser.companionLaws(Self.output("""
        VERIFY_DEFAULT_RESULT: PASS
        VERIFY_DEFAULT_LAW_C1_BEGIN
        VERIFY_DEFAULT_LAW_C1_RESULT: PASS
        VERIFY_DEFAULT_LAW_C2_BEGIN
        VERIFY_DEFAULT_LAW_C2_RESULT: FAIL
        VERIFY_DEFAULT_LAW_C2_TRIAL: 7
        VERIFY_DEFAULT_LAW_C2_INPUT: [3]
        VERIFY_DEFAULT_LAW_C2_OUTPUT: [3, 3] vs [3]
        """))
        #expect(laws == [
            CompanionLawOutcome(law: "C1", status: .held),
            CompanionLawOutcome(law: "C2", status: .failed, trial: 7, input: "[3]", output: "[3, 3] vs [3]"),
        ])
        #expect(laws.refutation?.law == "C2")
        let trapped = VerifyResultParser.companionLaws(Self.output("VERIFY_DEFAULT_LAW_C1_BEGIN", exit: 133))
        #expect(trapped == [CompanionLawOutcome(law: "C1", status: .trapped)])
    }

    @Test("a companion failure leaves idempotence's verdict a pass, and nothing ran means nothing")
    func verdictIsUnmoved() {
        let stdout = """
        VERIFY_DEFAULT_RESULT: PASS
        VERIFY_DEFAULT_TRIALS: 100
        VERIFY_DEFAULT_LAW_C1_BEGIN
        VERIFY_DEFAULT_LAW_C1_RESULT: FAIL
        VERIFY_EDGE_RESULT: PASS
        VERIFY_EDGE_TRIALS: 100
        """
        guard case .bothPass = VerifyResultParser.parse(Self.output(stdout)) else {
            Issue.record("a companion failure moved the verdict")
            return
        }
        #expect(VerifyResultParser.companionLaws(Self.output("VERIFY_DEFAULT_RESULT: FAIL")).isEmpty)
        #expect(VerifyResultParser.recordedCompanionLaws(Self.output("VERIFY_DEFAULT_RESULT: PASS")) == nil)
    }

    /// #734's second review: a trap in a companion must not turn idempotence's verdict into an
    /// error. It must not read as a crash in the edge pass either, which had not started.
    @Test("a trap inside a companion keeps idempotence's pass, and claims no boundary trials")
    func trapInsideACompanionKeepsVerdict() {
        let output = Self.output("""
        VERIFY_DEFAULT_RESULT: PASS
        VERIFY_DEFAULT_TRIALS: 100
        VERIFY_DEFAULT_LAW_C1_BEGIN
        VERIFY_DEFAULT_LAW_C1_RESULT: PASS
        VERIFY_DEFAULT_LAW_C2_BEGIN
        """, exit: 133)
        #expect(VerifyResultParser.parse(output) == .bothPass(defaultTrials: 100, edgeTrials: 0, edgeSampled: 0))
        #expect(VerifyResultParser.companionLaws(output).refutation?.status == .trapped)
    }

    /// Printing the element that failed C1 runs its own `description`, which can crash.
    @Test("a crash while printing a companion's failure is not blamed on the edge pass")
    func crashAfterACompanionFailed() {
        let output = Self.output("""
        VERIFY_DEFAULT_RESULT: PASS
        VERIFY_DEFAULT_TRIALS: 100
        VERIFY_DEFAULT_LAW_C1_BEGIN
        VERIFY_DEFAULT_LAW_C1_RESULT: FAIL
        VERIFY_DEFAULT_LAW_C1_TRIAL: 0
        """, exit: 133)
        #expect(VerifyResultParser.parse(output) == .bothPass(defaultTrials: 100, edgeTrials: 0, edgeSampled: 0))
        #expect(VerifyResultParser.companionLaws(output) == [CompanionLawOutcome(law: "C1", status: .failed, trial: 0)])
    }

    /// SIGKILL comes from outside, so it says nothing about the law it interrupted.
    @Test("a run killed inside a companion is an error, and that law was not checked")
    func killedInsideACompanion() {
        let output = Self.output("""
        VERIFY_DEFAULT_RESULT: PASS
        VERIFY_DEFAULT_LAW_C1_BEGIN
        VERIFY_DEFAULT_LAW_C1_RESULT: PASS
        VERIFY_DEFAULT_LAW_C2_BEGIN
        """, exit: 9)
        guard case .error = VerifyResultParser.parse(output) else {
            Issue.record("expected .error; got \(VerifyResultParser.parse(output))")
            return
        }
        #expect(VerifyResultParser.companionLaws(output) == [CompanionLawOutcome(law: "C1", status: .held)])
    }

    /// #753 — the laws ran first, so a boundary value that ends the run takes nothing from them.
    @Test("a boundary failure or crash keeps the companions' results", arguments: [
        ("VERIFY_EDGE_RESULT: FAIL\nVERIFY_EDGE_TRIAL: 3\nVERIFY_EDGE_INPUT: [1]", Int32(1)),
        ("", Int32(133)),
    ])
    func boundaryEndKeepsCompanions(edge: String, exit: Int32) {
        let output = Self.output("""
        VERIFY_DEFAULT_RESULT: PASS
        VERIFY_DEFAULT_TRIALS: 100
        VERIFY_DEFAULT_LAW_C1_BEGIN
        VERIFY_DEFAULT_LAW_C1_RESULT: FAIL
        VERIFY_DEFAULT_LAW_C2_BEGIN
        VERIFY_DEFAULT_LAW_C2_RESULT: PASS
        \(VerifyResultParser.companionLawsEnd)
        \(edge)
        """, exit: exit)
        switch VerifyResultParser.parse(output) {
        case .edgeCaseAdvisory where exit == 1, .edgePassTrapped where exit == 133: break
        case let other: Issue.record("the companions moved the boundary verdict: \(other)")
        }
        #expect(VerifyResultParser.companionLaws(output).map(\.status) == [.failed, .held])
    }

    @Test("a trap with no companion running is still an error")
    func trapOutsideACompanionIsAnError() {
        let output = Self.output("VERIFY_DEFAULT_RESULT: PASS\nVERIFY_EDGE_RESULT: PASS\n", exit: 133)
        guard case .error = VerifyResultParser.parse(output) else {
            Issue.record("expected .error; got \(VerifyResultParser.parse(output))")
            return
        }
    }

    // MARK: - Accept-check and rendering

    @Test("accept-check reports a binding companion failure as a regression")
    func acceptCheckNowFails() {
        let failing = SwiftInferCommand.Verify.VerifyRun(
            outcome: .bothPass(defaultTrials: 100, edgeTrials: 100, edgeSampled: 0),
            rendered: "",
            companionLaws: [CompanionLawOutcome(law: "C2", status: .failed)]
        )
        let check = SwiftInferCommand.AcceptCheck.classify(run: failing, owesCountLaws: true)
        #expect(check.kind == .nowFails)
        #expect(check.detail == "companion law C2 failed")
        let holding = SwiftInferCommand.Verify.VerifyRun(
            outcome: .bothPass(defaultTrials: 100, edgeTrials: 100, edgeSampled: 0), rendered: ""
        )
        #expect(SwiftInferCommand.AcceptCheck.classify(run: holding, owesCountLaws: false).kind == .stillPasses)
    }

    /// #753 — accepting the row also accepted C1 and C2, so a run that never checked them can't
    /// answer for the accepted test.
    @Test("accept-check says when an accepted count law was not checked")
    func acceptCheckNamesUncheckedLaws() {
        typealias Check = SwiftInferCommand.AcceptCheck
        let edge = EdgeCaseDetail(trial: 3, input: "[1]", forward: "[]", inverse: "[1]", caseIndex: -1)
        let held = ["C1", "C2"].map { CompanionLawOutcome(law: $0, status: .held) }
        func check(
            _ outcome: VerifyOutcome, _ laws: [CompanionLawOutcome], owes: Bool = true
        ) -> (kind: PostAcceptanceOutcomeKind, detail: String?) {
            Check.classify(run: .init(outcome: outcome, rendered: "", companionLaws: laws), owesCountLaws: owes)
        }
        let advisory = VerifyOutcome.edgeCaseAdvisory(defaultTrials: 100, edge: edge)
        let passed = VerifyOutcome.bothPass(defaultTrials: 100, edgeTrials: 100, edgeSampled: 0)
        for outcome in [advisory, passed] {
            #expect(check(outcome, held).kind == .stillPasses)
            #expect(check(outcome, [], owes: false).kind == .stillPasses, "no count law was accepted")
            let neither = check(outcome, [])
            #expect(neither.kind == .error)
            #expect(neither.detail == "idempotence still holds, but count laws not checked: C1, C2")
            #expect(check(outcome, [held[0]]).detail?.hasSuffix("not checked: C2") == true)
        }
        #expect(check(.defaultFails(trial: 0, input: "", forwardResult: "", inverseResult: ""), []).kind == .nowFails)
        #expect(check(.error(reason: "build failed"), []).detail == "verify-error", "nothing held")
        let crashed = check(passed, [CompanionLawOutcome(law: "C1", status: .trapped)])
        #expect(crashed.kind == .nowFails, "C1 crashed, so C2 never ran: a failing test, not a missing one")
    }

    @Test("the accepted route wins in accept-check, and only on idempotence")
    func acceptedRoute() {
        let entry = SemanticIndexEntry(
            identityHash: "0x1", templateName: "idempotence", score: 45, tier: "Likely",
            primaryFunctionName: "dedupe(_:)", location: "D.swift:1", firstSeenAt: "t", lastSeenAt: "t"
        )
        let accepted = DedupeBody(route: .set)
        #expect(SwiftInferCommand.Verify.withAcceptedRoute(entry, accepted).dedupeBody == accepted)
        #expect(SwiftInferCommand.Verify.withAcceptedRoute(entry, nil).dedupeBody == nil)
        var rescanned = entry
        rescanned.dedupeBody = DedupeBody(route: .dictionary)
        #expect(
            SwiftInferCommand.Verify.withAcceptedRoute(rescanned, accepted).dedupeBody == accepted,
            "the accepted stub's laws win: keep-first C2 is `==`, which a hash-order body fails"
        )
        #expect(SwiftInferCommand.Verify.withAcceptedRoute(rescanned, nil).dedupeBody?.route == .dictionary)
        var other = entry
        other.templateName = "monotonicity"
        #expect(SwiftInferCommand.Verify.withAcceptedRoute(other, accepted).dedupeBody == nil)
    }

    @Test("rendering adds one line per law, says what a refutation means, and nothing when none ran")
    func rendering() {
        #expect(VerifyResultRenderer.renderCompanions([]).isEmpty)
        let text = VerifyResultRenderer.renderCompanions([
            CompanionLawOutcome(law: "C1", status: .held),
            CompanionLawOutcome(law: "C2", status: .failed, trial: 2, input: "[1]"),
        ])
        #expect(text.contains("companion law: C1 held: a singleton survives"))
        #expect(text.contains("companion law: C2 FAILED at trial 2: "))
        #expect(text.contains("→ not Verified"))
    }
}
