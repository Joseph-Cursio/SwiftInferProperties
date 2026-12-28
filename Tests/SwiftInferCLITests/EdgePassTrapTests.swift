@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// A run that passed its ordinary trials and then crashed on a boundary value.
///
/// It used to be reported as if no boundary pass had run. `VerifyPipelineTrapInputTests` builds and
/// runs the same cases.
@Suite("Verify — a crash in the boundary pass")
struct EdgePassTrapTests {

    // MARK: - Reading the run

    @Test("the outcome keeps the first pass's verdict and names the input that crashed the second")
    func crashNamesItsInput() {
        let outcome = parse(boundaryLines: [
            "VERIFY_TRIAL_DRAW: 0", #"VERIFY_TRIAL_INPUT: (0, "")"#, "VERIFY_TRIAL_INDEX: 0",
            "VERIFY_TRIAL_DRAW: 1", #"VERIFY_TRIAL_INPUT: (9223372036854775807, "")"#, "VERIFY_TRIAL_INDEX: 1",
        ])
        #expect(outcome == .edgePassTrapped(defaultTrials: 100, trap: EdgePassTrap(
            site: .calling(trial: 1, input: #"(9223372036854775807, "")"#),
            runtimeMessage: "Fatal error: overflow"
        )))
    }

    /// A `String` prints raw, and `"a\n- b"` is one of its boundary values. What the predicate
    /// prints before it crashes is not part of the value.
    @Test("an input that spans lines is read whole, without the subject's own output")
    func inputSpanningLines() {
        let outcome = parse(boundaryLines: [
            "VERIFY_TRIAL_DRAW: 0", "VERIFY_TRIAL_INPUT: a", "- b", "VERIFY_TRIAL_INDEX: 0", "printed by the subject",
        ])
        #expect(site(of: outcome) == .calling(trial: 0, input: "a\n- b"))
    }

    /// Trial 0 returned, so its input is not the one that crashed.
    @Test("a crash while building a value blames no input")
    func crashWhileDrawing() {
        let outcome = parse(boundaryLines: [
            "VERIFY_TRIAL_DRAW: 0", "VERIFY_TRIAL_INPUT: 1", "VERIFY_TRIAL_INDEX: 0", "VERIFY_TRIAL_DRAW: 1",
        ])
        #expect(site(of: outcome) == .drawing(trial: 1))
    }

    /// The first pass prints the same trial markers, and its inputs all returned.
    @Test("the first pass's inputs are never blamed for the second pass's crash")
    func firstPassInputsAreIgnored() {
        #expect(site(of: parse(boundaryLines: [])) == .unrecorded)
    }

    /// The counterexample is printed before the shrink phase looks for a smaller one, which can
    /// divide by zero.
    @Test("a counterexample found before the crash is reported as one")
    func crashWhileShrinking() {
        let outcome = parse(boundaryLines: [
            "VERIFY_EDGE_RESULT: FAIL", "VERIFY_EDGE_TRIAL: 1", "VERIFY_EDGE_INPUT: (0, 1)",
            "VERIFY_EDGE_FORWARD: 1", "VERIFY_EDGE_INVERSE: 2",
        ])
        let edge = EdgeCaseDetail(trial: 1, input: "(0, 1)", forward: "1", inverse: "2", caseIndex: -1)
        #expect(outcome == .edgeCaseAdvisory(defaultTrials: 100, edge: edge))
    }

    @Test("the crash message is the last one on stderr, not one the subject logged earlier")
    func lastMessageWins() {
        let output = VerifierSubprocess.Output(
            exitCode: 5, stdout: "", stderr: "recovered from Fatal error: old\nmain.swift:9: Precondition failed\n"
        )
        #expect(VerifyResultParser.runtimeMessage(from: output) == "main.swift:9: Precondition failed")
    }

    /// The parser tests above write the markers by hand, so this is what ties them to the stub.
    @Test("each trial prints that it is building a value, then the value, then the trial number")
    func stubPrintsTheMarkersInOrder() throws {
        let source = try StrategistDispatchEmitter.emit(.init(
            carrier: "Int", typeShape: nil, template: "predicate", functionCalls: ["isFine"],
            seedHex: .init(stateA: 1, stateB: 2, stateC: 3, stateD: 4), trialBudget: .small
        ))
        let steps = [
            #"print("\nVERIFY_TRIAL_DRAW: \(trial)")"#, "let candidate = defaultGenerator.run(using: &rng)",
            #"print("\nVERIFY_TRIAL_INPUT: \(candidate)")"#, #"print("VERIFY_TRIAL_INDEX: \(trial)")"#,
            "_ = isFine(candidate)", #"print("\nVERIFY_DEFAULT_RESULT: PASS")"#,
        ]
        let positions = try steps.map { try #require(source.range(of: $0), "missing: \($0)").lowerBound }
        #expect(positions == positions.sorted())
    }

    // MARK: - The ordinary pass reads the same markers

    @Test("a crash in the ordinary pass names the last input, not the first")
    func ordinaryCrashNamesTheLastInput() {
        let outcome = VerifyResultParser.parse(.init(exitCode: 5, stdout: """
        VERIFY_TRIAL_CARRIER: Int
        VERIFY_TRIAL_DRAW: 0
        VERIFY_TRIAL_INPUT: 1
        VERIFY_TRIAL_INDEX: 0
        VERIFY_TRIAL_DRAW: 1
        VERIFY_TRIAL_INPUT: 7
        VERIFY_TRIAL_INDEX: 1
        """, stderr: ""))
        guard case let .defaultFails(detail) = outcome else {
            Issue.record("expected .defaultFails; got \(outcome)")
            return
        }
        #expect(detail.input == "7")
        #expect(detail.trial == 1)
    }

    @Test("a crash while the ordinary pass builds a value refutes nothing")
    func ordinaryCrashWhileDrawingIsNotARefutation() {
        let outcome = VerifyResultParser.parse(.init(exitCode: 5, stdout: """
        VERIFY_TRIAL_CARRIER: Int
        VERIFY_TRIAL_DRAW: 0
        VERIFY_TRIAL_INPUT: (1, Account(id: 1))
        VERIFY_TRIAL_INDEX: 0
        VERIFY_TRIAL_DRAW: 1
        """, stderr: ""))
        guard case .error = outcome else {
            Issue.record("expected .error; got \(outcome)")
            return
        }
    }

    // MARK: - What the user reads

    @Test("the report says the edge pass crashed, on which input, and never that none ran")
    func reportNamesTheCrash() {
        let rendered = render(.calling(trial: 1, input: "a\n- b"))
        #expect(rendered.hasPrefix("⚠ verify holds for ordinary values; the edge pass crashed:"))
        #expect(rendered.contains("default pass 100/100"))
        #expect(rendered.contains(#"crashed at trial 1 on input "a\n- b""#), "got:\n\(rendered)")
        #expect(rendered.contains("stderr: Fatal error: overflow"))
        #expect(!rendered.contains("no edge pass ran"))
        #expect(!rendered.contains("all pass"))
    }

    @Test("the report doesn't invent an input it wasn't given")
    func reportWithoutAnInput() {
        #expect(render(.drawing(trial: 4)).contains("while building the input for trial 4, before the call"))
        #expect(render(.unrecorded).contains("doesn't record which input"))
    }

    // MARK: - What is saved

    /// The boundary pass can't retract the first pass's verdict, so the saved outcome stays a pass.
    @Test("both ways of saving the run keep it a pass and add the crash to its detail")
    func savedAsAPass() {
        let outcome = VerifyOutcome.edgePassTrapped(
            defaultTrials: 100, trap: EdgePassTrap(site: .calling(trial: 1, input: "a\n- b"), runtimeMessage: nil)
        )
        let expected = #"defaultTrials=100 edgePass=trapped edgeInput="a\n- b""#
        let single = VerifyEvidenceRecorder.evidence(for: outcome)
        #expect(single.outcome == .measuredBothPass)
        #expect(single.detail == expected)
        let surveyed = SwiftInferCommand.Verify.surveyRecord(from: outcome, context: .init(
            identityHash: "0x0", templateName: "predicate", primaryFunctionName: "isFine", carrier: "String",
            tier: nil, subjectFingerprint: nil, lawDataFingerprint: nil, target: nil
        ))
        #expect(surveyed.outcome == .measuredBothPass)
        #expect(surveyed.outcomeDetail == expected)
        #expect(surveyed.counterexample == nil)
    }

    /// A `Set` prints in a different order in every process, so the same crash would otherwise be
    /// listed as a change between two runs of unchanged code.
    @Test("comparing two runs ignores the input, and still sees that the pass crashed")
    func comparingRunsIgnoresTheInput() {
        let trapped = "defaultTrials=100 edgePass=trapped"
        let (one, other) = (#"\#(trapped) edgeInput=["a", "b"]"#, #"\#(trapped) edgeInput=["b", "a"]"#)
        #expect(!SurveyRunDiff.detailsDiffer(one, other))
        #expect(SurveyRunDiff.detailsDiffer("defaultTrials=100 edgeTrials=100 edgeSampled=0", trapped))
    }

    @Test("a very long input is cut in the saved detail")
    func longInputIsCut() {
        let input = String(repeating: "x", count: 900)
        let trap = EdgePassTrap(site: .calling(trial: 0, input: input), runtimeMessage: nil)
        let detail = VerifyEvidenceRecorder.trappedEdgePassDetail(defaultTrials: 100, trap: trap)
        #expect(detail.count < 260)
        #expect(detail.hasSuffix("…"))
    }

    // MARK: - Helpers

    /// A run whose first pass passed, then printed `boundaryLines` and died on a signal.
    private func parse(boundaryLines: [String]) -> VerifyOutcome {
        let firstPass = [
            "VERIFY_TRIAL_CARRIER: Int", "VERIFY_TRIAL_DRAW: 99", "VERIFY_TRIAL_INPUT: 42", "VERIFY_TRIAL_INDEX: 99",
            "VERIFY_DEFAULT_RESULT: PASS", "VERIFY_DEFAULT_TRIALS: 100", "VERIFY_TRIAL_CARRIER: Int",
        ]
        return VerifyResultParser.parse(.init(
            exitCode: 5, stdout: (firstPass + boundaryLines).joined(separator: "\n"), stderr: "Fatal error: overflow\n"
        ))
    }

    private func site(of outcome: VerifyOutcome) -> EdgePassTrap.Site? {
        guard case let .edgePassTrapped(_, trap) = outcome else { return nil }
        return trap.site
    }

    private func render(_ site: EdgePassTrap.Site) -> String {
        VerifyResultRenderer.render(
            .edgePassTrapped(
                defaultTrials: 100, trap: EdgePassTrap(site: site, runtimeMessage: "Fatal error: overflow")
            ),
            context: .init(
                templateName: "predicate", forwardName: "isFine", inverseName: "isFine", carrierType: "String"
            )
        )
    }
}
