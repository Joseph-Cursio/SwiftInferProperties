import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// A run that printed its result and then died. The result stands.
///
/// `VerifyPipelineShrinkCrashTests` builds and runs a crash while shrinking.
@Suite("Verify — a counterexample printed before a crash")
struct CrashAfterCounterexampleTests {

    private static let failure = [
        "VERIFY_DEFAULT_RESULT: FAIL", "VERIFY_DEFAULT_TRIAL: 3", "VERIFY_DEFAULT_INPUT: (-7, 5)",
        "VERIFY_DEFAULT_FORWARD: 1", "VERIFY_DEFAULT_INVERSE: -1", "VERIFY_DEFAULT_INPUT_SOURCE: (-7, 5)",
    ]

    /// Shrinking calls the function on smaller values, and one of them can crash it. `9` is what the
    /// system sends to a process that ran out of memory: whoever ended the run, the law had failed.
    @Test(
        "a counterexample printed before the run died is a refutation",
        arguments: [SIGTRAP, SIGBUS, SIGSEGV, SIGKILL, 128 + SIGTRAP, 128 + SIGKILL]
    )
    func counterexampleStands(exitCode: Int32) {
        let outcome = parse(Self.failure, exitCode: exitCode)
        #expect(outcome == .defaultFails(DefaultFailDetail(
            trial: 3, input: "(-7, 5)", forwardResult: "1", inverseResult: "-1", inputSource: "(-7, 5)"
        )))
    }

    /// With no `SHRUNK` marker, only `VERIFY_SHRINK_BEGIN` ends the last value. `inputSource` becomes
    /// a regression test.
    @Test("what the function prints while shrinking is not part of the counterexample")
    func shrinkOutputIsNotTheInput() {
        let outcome = parse(Self.failure + ["VERIFY_SHRINK_BEGIN", "merging", "merging"], exitCode: SIGTRAP)
        guard case let .defaultFails(detail) = outcome else {
            Issue.record("expected .defaultFails; got \(outcome)")
            return
        }
        #expect(detail.inputSource == "(-7, 5)")
        #expect(detail.shrink == nil)
    }

    /// Only the input of a law that shrinks is a number. Its result can be a `String`.
    @Test("a result that spans lines is read whole when the run died while shrinking")
    func resultSpanningLines() {
        let lines = Array(Self.failure.dropLast(2))
            + ["VERIFY_DEFAULT_INVERSE: x", "9", "VERIFY_SHRINK_BEGIN", "log"]
        guard case let .defaultFails(detail) = parse(lines, exitCode: SIGTRAP) else {
            Issue.record("expected .defaultFails")
            return
        }
        #expect(detail.inverseResult == "x\n9")
    }

    /// Printing a value runs its `description`, which can crash.
    @Test("a run that died before printing the input has no counterexample to report")
    func inputNeverPrinted() {
        guard case .error = parse(Array(Self.failure.prefix(2)), exitCode: SIGTRAP) else {
            Issue.record("expected .error")
            return
        }
    }

    @Test("a completed shrink phase leaves the source of the first input alone too")
    func shrinkOutputBeforeTheShrunkMarker() {
        let lines = Self.failure
            + ["VERIFY_SHRINK_BEGIN", "merging", "VERIFY_DEFAULT_SHRUNK: (-1, 0)", "VERIFY_SHRINK_STEPS: 2"]
        guard case let .defaultFails(detail) = parse(lines, exitCode: 1) else {
            Issue.record("expected .defaultFails")
            return
        }
        #expect(detail.inputSource == "(-7, 5)")
        #expect(detail.shrink == ShrinkTrace(minimal: "(-1, 0)", steps: 2))
    }

    /// An exit code no crash explains is still not trusted.
    @Test("a counterexample with an unexplained exit code stays an error")
    func unexplainedExitCode() {
        guard case .error = parse(Self.failure, exitCode: 0) else {
            Issue.record("expected .error")
            return
        }
    }

    // MARK: - Signals in the boundary pass

    private static let ordinaryPass = ["VERIFY_DEFAULT_RESULT: PASS", "VERIFY_DEFAULT_TRIALS: 100"]

    /// The blank line comes from the newline before `SHRUNK`. It used to be read into the result.
    @Test(
        "a boundary counterexample stands too, with its values as printed",
        arguments: [
            ([], SIGKILL), (["log", "", "VERIFY_EDGE_SHRUNK: 0", "VERIFY_SHRINK_STEPS: 1"], 1),
        ] as [([String], Int32)]
    )
    func boundaryCounterexampleStands(afterShrinkBegan: [String], exitCode: Int32) {
        let outcome = parse(Self.ordinaryPass + [
            "VERIFY_EDGE_RESULT: FAIL", "VERIFY_EDGE_TRIAL: 1", "VERIFY_EDGE_INPUT: 7",
            "VERIFY_EDGE_FORWARD: 5", "VERIFY_EDGE_INVERSE: -5", "VERIFY_SHRINK_BEGIN",
        ] + afterShrinkBegan, exitCode: exitCode)
        let edge = EdgeCaseDetail(trial: 1, input: "7", forward: "5", inverse: "-5", caseIndex: -1)
        #expect(outcome == .edgeCaseAdvisory(defaultTrials: 100, edge: edge))
    }

    @Test("a bus error in the boundary pass is a crash like any other")
    func busErrorIsACrash() {
        #expect(parse(Self.ordinaryPass, exitCode: SIGBUS) == .edgePassTrapped(
            defaultTrials: 100, trap: EdgePassTrap(site: .unrecorded, runtimeMessage: nil)
        ))
    }

    /// The function doesn't send itself SIGKILL, so the run was stopped from outside and says
    /// nothing about where. It can be run again.
    @Test("a boundary pass killed from outside is not reported as a crash")
    func killedBoundaryPass() {
        guard case .error = parse(Self.ordinaryPass, exitCode: SIGKILL) else {
            Issue.record("expected .error")
            return
        }
    }

    private func parse(_ lines: [String], exitCode: Int32) -> VerifyOutcome {
        VerifyResultParser.parse(VerifierSubprocess.Output(
            exitCode: exitCode, stdout: lines.joined(separator: "\n") + "\n", stderr: ""
        ))
    }
}
