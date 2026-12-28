import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// A run that is stopped at its time limit after the default pass had held (`EdgePassTimeout`).
///
/// Each test runs a real program, a shell script that prints what a stub prints and then never ends.
/// `VerifyPipelineTimeoutTests` does the same with a stub that was built.
@Suite("Verify — a run stopped at its time limit")
struct EdgePassTimeoutTests {

    private static let ordinaryPass = [
        "VERIFY_TRIAL_DRAW: 99", "VERIFY_TRIAL_INPUT: 42", "VERIFY_TRIAL_INDEX: 99",
        "VERIFY_DEFAULT_RESULT: PASS", "VERIFY_DEFAULT_TRIALS: 100",
    ]

    // MARK: - What the run said before it was stopped

    @Test("a hang in the boundary pass keeps the first pass's verdict and names the input")
    func boundaryHangKeepsTheVerdict() throws {
        let outcome = VerifyResultParser.parse(try run(Self.ordinaryPass + [
            "VERIFY_TRIAL_DRAW: 0", "VERIFY_TRIAL_INPUT:  ", "VERIFY_TRIAL_INDEX: 0",
        ]))
        #expect(outcome == Self.timedOut(.edgePass(.calling(trial: 0, input: " "))))
    }

    @Test("a boundary pass stopped before its first call names no input, and not the first pass's")
    func noInputToName() throws {
        #expect(VerifyResultParser.parse(try run(Self.ordinaryPass)) == Self.timedOut(.edgePass(.unrecorded)))
        let drawing = try run(Self.ordinaryPass + ["VERIFY_TRIAL_DRAW: 0"])
        #expect(VerifyResultParser.parse(drawing) == Self.timedOut(.edgePass(.drawing(trial: 0))))
    }

    @Test("a run that hangs after both passes held is a full pass")
    func hangAfterBothPasses() throws {
        let output = try run(Self.ordinaryPass + [
            "VERIFY_EDGE_RESULT: PASS", "VERIFY_EDGE_TRIALS: 100", "VERIFY_EDGE_SAMPLED: 4",
        ])
        #expect(VerifyResultParser.parse(output) == .bothPass(defaultTrials: 100, edgeTrials: 100, edgeSampled: 4))
    }

    /// Shrinking starts after the counterexample is printed, and calls the function again.
    @Test("a counterexample stands when shrinking it never ends")
    func counterexampleStands() throws {
        let failed = try run([
            "VERIFY_DEFAULT_RESULT: FAIL", "VERIFY_DEFAULT_TRIAL: 3", "VERIFY_DEFAULT_INPUT: 7", "VERIFY_SHRINK_BEGIN",
        ])
        guard case let .defaultFails(detail) = VerifyResultParser.parse(failed) else {
            Issue.record("expected .defaultFails; got \(VerifyResultParser.parse(failed))")
            return
        }
        #expect(detail.input == "7")
        let advisory = try run(Self.ordinaryPass + [
            "VERIFY_EDGE_RESULT: FAIL", "VERIFY_EDGE_TRIAL: 1", "VERIFY_EDGE_INPUT: 8", "VERIFY_SHRINK_BEGIN",
        ])
        guard case .edgeCaseAdvisory = VerifyResultParser.parse(advisory) else {
            Issue.record("expected .edgeCaseAdvisory; got \(VerifyResultParser.parse(advisory))")
            return
        }
    }

    /// Two of these printed a marker line, so partial output alone must not count as a verdict.
    @Test("a run stopped before the first pass had a verdict is still an error", arguments: [
        [], ["VERIFY_TRIAL_DRAW: 0", "VERIFY_TRIAL_INPUT: 1", "VERIFY_TRIAL_INDEX: 0"], ["VERIFY_DEFAULT_RESULT: FAIL"],
    ])
    func noVerdictIsAnError(printed: [String]) {
        #expect {
            try run(printed)
        } throws: { error in
            guard case let .runnerCrashed(reason)? = error as? VerifyError else { return false }
            return reason.hasPrefix("timed-out:")
        }
    }

    @Test("output cut off inside a character doesn't lose the verdict printed before it")
    func outputCutInsideACharacter() throws {
        let output = try run(Self.ordinaryPass, then: #"printf '\303'; "#)
        #expect(VerifyResultParser.parse(output) == Self.timedOut(.edgePass(.unrecorded)))
    }

    /// The call that never returns may print the whole time. Reading all of it took minutes.
    @Test("a flood of output after the last marker is dropped, and what came before it is not")
    func floodIsDropped() throws {
        let output = try run(
            Self.ordinaryPass + ["VERIFY_TRIAL_DRAW: 0", "VERIFY_TRIAL_INPUT: 1", "VERIFY_TRIAL_INDEX: 0"],
            then: "yes noise | head -c 1048576; yes noise | head -c 1048576 >&2; "
        )
        #expect(VerifyResultParser.parse(output) == Self.timedOut(.edgePass(.calling(trial: 0, input: "1"))))
        #expect(output.stdout.utf8.count < 70_000)
        #expect(output.stderr.utf8.count < 70_000)
        let nothing = try? run([], then: "yes noise | head -c 1048576; ")
        #expect(nothing == nil)
    }

    /// The process it started can't be found and killed once its parent has gone, so the pipe never
    /// reaches its end.
    @Test("a process left holding the output open doesn't lose the verdict")
    func outputHeldOpen() throws {
        let output = try run(Self.ordinaryPass, then: "(sleep 50 &); ")
        #expect(VerifyResultParser.parse(output) == Self.timedOut(.edgePass(.unrecorded)))
    }

    // MARK: - The companion laws, which run between the two passes

    @Test("a hang in a companion law names the law, and neither fails it nor blames a boundary value")
    func companionHang() throws {
        let output = try run(Self.ordinaryPass + [
            "VERIFY_DEFAULT_LAW_C1_BEGIN", "VERIFY_DEFAULT_LAW_C1_RESULT: PASS", "VERIFY_DEFAULT_LAW_C2_BEGIN",
        ])
        let outcome = VerifyResultParser.parse(output)
        let laws = VerifyResultParser.companionLaws(output)
        #expect(outcome == Self.timedOut(.companionLaw("C2")))
        #expect(laws == [CompanionLawOutcome(law: "C1", status: .held)])
        // The accepted test runs C2 too, so nothing can be said for it.
        let check = SwiftInferCommand.AcceptCheck.classify(
            run: .init(outcome: outcome, rendered: "", companionLaws: laws), owesCountLaws: true
        )
        #expect(check.kind == .error)
        #expect(check.detail?.hasSuffix("not checked: C2") == true)
    }

    @Test("a hang after the companion laws is the boundary pass's")
    func hangAfterTheCompanions() throws {
        let output = try run(Self.ordinaryPass + [
            "VERIFY_DEFAULT_LAW_C1_BEGIN", "VERIFY_DEFAULT_LAW_C1_RESULT: FAIL", VerifyResultParser.companionLawsEnd,
        ])
        #expect(VerifyResultParser.parse(output) == Self.timedOut(.edgePass(.unrecorded)))
        #expect(VerifyResultParser.companionLaws(output).map(\.status) == [.failed])
    }

    // MARK: - What the user reads

    @Test("the report says the pass was stopped, and never that it crashed, passed or didn't run")
    func report() {
        let rendered = render(.edgePass(.calling(trial: 3, input: " a")))
        #expect(rendered.hasPrefix("⚠ verify holds for ordinary values; the edge pass didn't finish:"))
        #expect(rendered.contains("default pass 100/100"))
        #expect(rendered.contains(#"stopped after 300 s, the limit for the whole run, at trial 3 on input " a""#))
        #expect(rendered.contains("or the run is only slow"))
        #expect(render(.edgePass(.drawing(trial: 4))).contains("while building the input for trial 4"))
        #expect(render(.edgePass(.unrecorded)).contains("doesn't record which input"))
        let companion = render(.companionLaw("C2"))
        #expect(companion.hasPrefix("⚠ verify holds for ordinary values; the edge pass was not reached:"))
        #expect(companion.contains("before C2 was done; boundary values were not tried"))
        for text in [rendered, companion] {
            #expect(!text.contains("crash"))
            #expect(!text.contains("all pass"))
            #expect(!text.contains("no edge pass ran"))
        }
    }

    // MARK: - What is saved

    @Test("both ways of saving the run keep it a pass and say how it ended", arguments: [
        (EdgePassTimeout.Site.edgePass(.calling(trial: 0, input: " a")), #"edgePass=timed-out edgeInput=" a""#),
        (.edgePass(.unrecorded), "edgePass=timed-out"),
        (.companionLaw("C2"), "edgePass=not-reached timedOutIn=C2"),
    ])
    func savedAsAPass(site: EdgePassTimeout.Site, expected: String) {
        let outcome = Self.timedOut(site, limit: 300)
        let single = VerifyEvidenceRecorder.evidence(for: outcome)
        #expect(single.outcome == .measuredBothPass)
        #expect(single.detail == "defaultTrials=100 \(expected)")
        let surveyed = SwiftInferCommand.Verify.surveyRecord(from: outcome, context: .init(
            identityHash: "0x0", templateName: "predicate", primaryFunctionName: "isFine", carrier: "String",
            tier: nil, subjectFingerprint: nil, lawDataFingerprint: nil, target: nil
        ))
        #expect(surveyed.outcome == .measuredBothPass)
        #expect(surveyed.outcomeDetail == single.detail)
    }

    /// A slow run is stopped on another input each time.
    @Test("comparing two runs ignores the input it was stopped on, and sees a crash become a timeout")
    func comparingRuns() {
        let stopped = "defaultTrials=100 edgePass=timed-out"
        #expect(!SurveyRunDiff.detailsDiffer(stopped + " edgeInput=1", stopped + " edgeInput=2"))
        #expect(SurveyRunDiff.detailsDiffer(stopped, "defaultTrials=100 edgePass=trapped"))
    }

    // MARK: - Helpers

    /// Long enough for a shell to start and print on a busy machine.
    private static let limit = 5

    private static func timedOut(_ site: EdgePassTimeout.Site, limit: Int = limit) -> VerifyOutcome {
        .edgePassTimedOut(defaultTrials: 100, timeout: EdgePassTimeout(site: site, limit: limit))
    }

    /// Runs a program at the verifier's own path that prints `lines`, then hangs.
    private func run(_ lines: [String], then more: String = "") throws -> VerifierSubprocess.Output {
        let workdir = FileManager.default.temporaryDirectory
            .appendingPathComponent("verify-timeout-\(UUID().uuidString)")
        let debug = workdir.appendingPathComponent(".build/debug")
        try FileManager.default.createDirectory(at: debug, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workdir) }
        let printed = lines.map { "echo '\($0)'; " }.joined()
        let program = debug.appendingPathComponent("SwiftInferVerifier")
        try "#!/bin/sh\n\(printed)\(more)exec sleep 60\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return try VerifierSubprocess.runVerifierBinary(workdir: workdir, timeout: Double(Self.limit))
    }

    private func render(_ site: EdgePassTimeout.Site) -> String {
        VerifyResultRenderer.render(Self.timedOut(site, limit: 300), context: .init(
            templateName: "predicate", forwardName: "isFine", inverseName: "isFine", carrierType: "String"
        ))
    }
}
