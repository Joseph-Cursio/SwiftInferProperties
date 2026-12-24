import Foundation

/// The edge-pass counterexample data carried by
/// `VerifyOutcome.edgeCaseAdvisory`.
///
/// Grouped into a struct so the enum case stays within a readable
/// associated-value count. `defaultTrials` stays on the case itself —
/// it describes the *default* pass, not this edge counterexample.
public struct EdgeCaseDetail: Equatable, Sendable {
    /// The edge-pass trial index at which the counterexample surfaced.
    public let trial: Int
    /// The failing edge input, as rendered by the verifier stub.
    public let input: String
    /// The forward-call result on `input`.
    public let forward: String
    /// The inverse-call result on `input`.
    public let inverse: String
    /// The curated edge-case index — `-1` for a non-curated
    /// finite-slice value.
    public let caseIndex: Int

    public init(
        trial: Int,
        input: String,
        forward: String,
        inverse: String,
        caseIndex: Int
    ) {
        self.trial = trial
        self.input = input
        self.forward = forward
        self.inverse = inverse
        self.caseIndex = caseIndex
    }
}

/// V1.43.C — parses the two-pass verifier subprocess output into a
/// structured `VerifyOutcome` and renders it for human consumption.
///
/// **Four v1.43 outcomes** (extends v1.42's 3-way pass/fail/error):
///
///   - `.bothPass(defaultTrials:edgeTrials:edgeSampled:)` — strong
///     evidence; default + edge passes both clean.
///   - `.edgeCaseAdvisory(defaultTrials:edge:)` — default pass clean,
///     edge pass surfaced a counterexample at a curated edge case (or,
///     less commonly, a finite-path value on the 90% slice —
///     `edge.caseIndex == -1`). Property holds for normal inputs but
///     breaks at a boundary.
///   - `.defaultFails(trial:input:forwardResult:inverseResult:)` —
///     default pass surfaced a counterexample; edge pass was skipped
///     by the runner per the proposal §2.2 row 3 short-circuit.
///   - `.error(reason:)` — build failure, runner crash, missing
///     markers, or unexpected exit code.
///
/// **Parsing convention.** The V1.43.B stub emits one
/// `VERIFY_DEFAULT_<KEY>:` or `VERIFY_EDGE_<KEY>:` line per data point.
/// The parser is tolerant of extra lines (build chatter, debug prints,
/// etc.) — it locates each marker by line prefix and ignores anything
/// else. Multiple matches of the same marker take the *first* hit.
/// v1.141 — the minimal counterexample a verify stub shrank the failing input
/// down to, plus how many steps it took. Bundled (like `EdgeCaseDetail`) so
/// `DefaultFailDetail` stays within the associated-value / parameter lints.
public struct ShrinkTrace: Equatable, Sendable {
    /// The minimal still-failing input, as rendered by the stub.
    public let minimal: String
    /// The number of shrink steps taken to reach `minimal`.
    public let steps: Int

    public init(minimal: String, steps: Int) {
        self.minimal = minimal
        self.steps = steps
    }
}

/// The two values of an operand law's counterexample, as `String(reflecting:)` printed them.
public struct OperandValues: Equatable, Sendable {
    public let value: String
    public let operand: String

    public init(value: String, operand: String) {
        self.value = value
        self.operand = operand
    }
}

/// The default-pass counterexample carried by `VerifyOutcome.defaultFails`.
/// Bundled into a struct (mirroring `EdgeCaseDetail`) so the enum case stays
/// within a readable associated-value count.
public struct DefaultFailDetail: Equatable, Sendable {
    /// The default-pass trial index at which the counterexample surfaced.
    public let trial: Int
    /// The first failing input, as rendered by the stub.
    public let input: String
    /// The forward-call result on `input`.
    public let forwardResult: String
    /// The inverse-call result on `input`.
    public let inverseResult: String
    /// The shrink result (v1.141), or `nil` when the stub ran no shrink phase.
    public let shrink: ShrinkTrace?
    /// The receiver and the operand apart, for a law with both; `nil` for every other law.
    public let operandValues: OperandValues?
    /// `input` as `String(reflecting:)` printed it, which can be read back as Swift; a pair or a triple
    /// is a tuple. `nil` for a law with an operand, and from a stub that prints `input` alone.
    /// Superseded by `shrink`, whose phase may add the subject's own output to it.
    public let inputSource: String?

    public init(
        trial: Int,
        input: String,
        forwardResult: String,
        inverseResult: String,
        shrink: ShrinkTrace? = nil,
        operandValues: OperandValues? = nil,
        inputSource: String? = nil
    ) {
        self.trial = trial
        self.input = input
        self.forwardResult = forwardResult
        self.inverseResult = inverseResult
        self.shrink = shrink
        self.operandValues = operandValues
        self.inputSource = inputSource
    }
}

public enum VerifyOutcome: Equatable, Sendable {
    case bothPass(defaultTrials: Int, edgeTrials: Int, edgeSampled: Int)
    case edgeCaseAdvisory(defaultTrials: Int, edge: EdgeCaseDetail)
    case defaultFails(DefaultFailDetail)
    case error(reason: String)

    /// Flat convenience constructor — keeps call sites ergonomic while the
    /// case itself carries a single bundled `DefaultFailDetail`. `shrink`
    /// defaults to none, so pre-v1.141 / non-shrinking emitters construct
    /// unchanged.
    public static func defaultFails(
        trial: Int,
        input: String,
        forwardResult: String,
        inverseResult: String,
        shrink: ShrinkTrace? = nil
    ) -> Self {
        .defaultFails(
            DefaultFailDetail(
                trial: trial,
                input: input,
                forwardResult: forwardResult,
                inverseResult: inverseResult,
                shrink: shrink
            )
        )
    }
}

/// Turns a verifier subprocess's `VERIFY_*` markers and exit code into a `VerifyOutcome`.
public enum VerifyResultParser {

    /// Parse a `VerifierSubprocess.Output` into a `VerifyOutcome`.
    ///
    /// Decision order (mutually exclusive by stub-side short-circuit):
    ///   1. `VERIFY_DEFAULT_RESULT: FAIL` + exit 1 → `.defaultFails`.
    ///   2. `VERIFY_DEFAULT_RESULT: PASS` + `VERIFY_EDGE_RESULT: FAIL`
    ///      + exit 1 → `.edgeCaseAdvisory`.
    ///   3. `VERIFY_DEFAULT_RESULT: PASS` + `VERIFY_EDGE_RESULT: PASS`
    ///      + exit 0 → `.bothPass`.
    ///   4. Otherwise → `.error` with a load-bearing reason including
    ///      the exit code and a short stdout snippet.
    public static func parse(_ output: VerifierSubprocess.Output) -> VerifyOutcome {
        let lines = markerLines(output.stdout)
        let defaultPass = lines.contains { $0.hasPrefix("VERIFY_DEFAULT_RESULT: PASS") }
        let defaultFail = lines.contains { $0.hasPrefix("VERIFY_DEFAULT_RESULT: FAIL") }
        let edgePass = lines.contains { $0.hasPrefix("VERIFY_EDGE_RESULT: PASS") }
        let edgeFail = lines.contains { $0.hasPrefix("VERIFY_EDGE_RESULT: FAIL") }

        if defaultFail, output.exitCode == 1 {
            return defaultFailure(from: lines)
        }

        // Every trial ran and none reached a state the law says anything about.
        if let reason = value(forMarker: "VERIFY_NOT_EXERCISED:", in: lines) {
            return .error(reason: reason)
        }

        if defaultPass, edgeFail, output.exitCode == 1 {
            let defaultTrials = Int(value(forMarker: "VERIFY_DEFAULT_TRIALS:", in: lines) ?? "") ?? 0
            let edgeTrial = Int(value(forMarker: "VERIFY_EDGE_TRIAL:", in: lines) ?? "") ?? -1
            let edgeInput = printedValue(forMarker: "VERIFY_EDGE_INPUT:", in: lines) ?? "(missing)"
            let edgeForward = printedValue(forMarker: "VERIFY_EDGE_FORWARD:", in: lines) ?? "(missing)"
            let edgeInverse = printedValue(forMarker: "VERIFY_EDGE_INVERSE:", in: lines) ?? "(missing)"
            let edgeCaseIndex = Int(value(forMarker: "VERIFY_EDGE_INDEX:", in: lines) ?? "") ?? -1
            return .edgeCaseAdvisory(
                defaultTrials: defaultTrials,
                edge: EdgeCaseDetail(
                    trial: edgeTrial,
                    input: edgeInput,
                    forward: edgeForward,
                    inverse: edgeInverse,
                    caseIndex: edgeCaseIndex
                )
            )
        }

        if defaultPass, edgePass, output.exitCode == 0 {
            let defaultTrials = Int(value(forMarker: "VERIFY_DEFAULT_TRIALS:", in: lines) ?? "") ?? 0
            let edgeTrials = Int(value(forMarker: "VERIFY_EDGE_TRIALS:", in: lines) ?? "") ?? 0
            let edgeSampled = Int(value(forMarker: "VERIFY_EDGE_SAMPLED:", in: lines) ?? "") ?? 0
            return .bothPass(
                defaultTrials: defaultTrials,
                edgeTrials: edgeTrials,
                edgeSampled: edgeSampled
            )
        }

        if let survived = verdictSurvivingTrappedEdgePass(
            defaultPass: defaultPass, edgePass: edgePass, output: output, lines: lines
        ) ?? verdictSurvivingTrappedCompanion(output, lines: lines) {
            return survived
        }

        // A trap that a TOTALITY law was hunting is a refutation, not an error.
        if let refuted = totalityRefutation(from: output, lines: lines) {
            return refuted
        }

        // A signal-terminated run gets the trap diagnosis; anything else the
        // generic parse-error detail.
        return .error(reason: trapReason(from: output) ?? parseErrorReason(from: output))
    }

    /// The `.defaultFails` decode. Extracted so `parse` stays inside the
    /// 50-line body cap once the trapped-edge-pass rule joined it.
    private static func defaultFailure(from lines: [String]) -> VerifyOutcome {
        let trial = Int(value(forMarker: "VERIFY_DEFAULT_TRIAL:", in: lines) ?? "") ?? -1
        let input = printedValue(forMarker: "VERIFY_DEFAULT_INPUT:", in: lines) ?? "(missing)"
        let forwardResult = printedValue(forMarker: "VERIFY_DEFAULT_FORWARD:", in: lines) ?? "(missing)"
        // v1.141: shrink markers are optional — emitters that don't yet
        // ship a shrink phase (or carriers with no shrinker) simply omit
        // them, leaving `shrunk == nil` / `shrinkSteps == 0`.
        let shrunk = printedValue(forMarker: "VERIFY_DEFAULT_SHRUNK:", in: lines)
        let shrinkSteps = Int(value(forMarker: "VERIFY_SHRINK_STEPS:", in: lines) ?? "") ?? 0
        // A shrink phase calls the subject between these two markers, and it may print. It runs only
        // over integers, whose results fit on one line.
        let inverseMarker = "VERIFY_DEFAULT_INVERSE:"
        let inverseResult = shrunk == nil
            ? printedValue(forMarker: inverseMarker, in: lines)
            : value(forMarker: inverseMarker, in: lines)
        return .defaultFails(
            DefaultFailDetail(
                trial: trial,
                input: input,
                forwardResult: forwardResult,
                inverseResult: inverseResult ?? "(missing)",
                shrink: shrunk.map { ShrinkTrace(minimal: $0, steps: shrinkSteps) },
                operandValues: operandValues(in: lines),
                inputSource: printedValue(forMarker: "VERIFY_DEFAULT_INPUT_SOURCE:", in: lines)
            )
        )
    }

    /// Pass 1 completed and printed PASS, then the run died before Pass 2
    /// reported. Because stdout is unbuffered in the stub, a marker that was
    /// printed survives the trap — so this is *not* an unevaluated law. Pass 1
    /// returned a verdict over the ordinary domain; only the advisory boundary
    /// sweep was lost.
    ///
    /// Reporting `.error` would discard a verdict the run actually produced.
    /// `x + 1` is the canonical case: monotone everywhere, traps at `Int.max`,
    /// which Pass 2 draws deliberately.
    private static func verdictSurvivingTrappedEdgePass(
        defaultPass: Bool,
        edgePass: Bool,
        output: VerifierSubprocess.Output,
        lines: [String]
    ) -> VerifyOutcome? {
        guard defaultPass, !edgePass, trapReason(from: output) != nil else { return nil }
        let defaultTrials = Int(value(forMarker: "VERIFY_DEFAULT_TRIALS:", in: lines) ?? "") ?? 0
        return .bothPass(defaultTrials: defaultTrials, edgeTrials: 0, edgeSampled: 0)
    }

    /// Signal-terminated exit codes. `Process.terminationStatus` reports the
    /// bare signal number for an uncaught signal; a shell reports `128 + n`.
    /// Both spellings reach here depending on how the run was launched.
    private static let crashSignals: Set<Int32> = [4, 5, 6, 8, 11]

    /// A crash diagnosis, or nil if the run did not die on a signal.
    ///
    /// **A trapped run is not a refutation.** The law was never evaluated: the
    /// generated input drove the code into a trap before any comparison
    /// happened. Reporting it as `.defaultFails` would fabricate a
    /// counterexample, and reporting it as a bare exit code — which is what
    /// happened before, alongside two empty streams — invites the reading "the
    /// tool is broken."
    ///
    /// Measured cause on the `SeedFocus` entry: `Score.init` sums `Signal.weight`
    /// with `.reduce(0, +)` while the strategist derives `Gen<Int>.int()` for
    /// that field, so two drawn weights overflow. `Int` is the type of `weight`;
    /// nothing in the type says eight of them must sum inside an `Int`. That is
    /// the road test's recurring finding in a third costume — a generator tuned
    /// for the *type* and mistuned for the code's *domain*.
    /// Stderr lines that carry the runtime's own account of why it trapped.
    ///
    /// **`Precondition failed` was missing, and its absence was measured.** The filter matched
    /// `Fatal error` and `Swift runtime failure` only, so
    ///
    ///     SystemPackage/SystemString.swift:110: Precondition failed
    ///
    /// was dropped, and five swift-system rows reported a trap with **no runtime message at
    /// all** — the single most informative line, discarded. Finding the cause meant rebuilding a
    /// stub by hand (`docs/measurements/criterion-a-swift-system.md` §8.3). A trap diagnosis
    /// whose evidence line is optional is a diagnosis that works on the cases you already
    /// understand.
    ///
    /// `Assertion failed` joins them for the same reason rather than on a fresh measurement: the
    /// generated stub is built in debug, `assert` fires there, and it is the same sentence from
    /// the same runtime. Excluding it would be an arbitrary line through one family of messages.
    static let runtimeFailureMarkers = [
        "Swift runtime failure", "Fatal error", "Precondition failed", "Assertion failed"
    ]

    static func trapReason(from output: VerifierSubprocess.Output) -> String? {
        let code = output.exitCode
        guard crashSignals.contains(code) || crashSignals.contains(code - 128) else { return nil }
        let signal = crashSignals.contains(code) ? code : code - 128

        var reason = "the verifier trapped (signal \(signal)) — the law was "
            + "neither confirmed nor refuted. A generated input drove the code "
            + "into a runtime trap before the property was compared, so this is "
            + "evidence about the generator's domain, not about the law. Two "
            + "causes, and the runtime message below tells them apart: a derived "
            + "generator wider than the code assumes (an unbounded Int drawn for "
            + "a field the code sums), or a COMPOSED recipe whose leaf generator "
            + "is correct and whose intermediate type rejects the value it builds."

        let runtimeMessage = output.stderr
            .split(separator: "\n")
            .first { line in Self.runtimeFailureMarkers.contains { line.contains($0) } }
        if let runtimeMessage {
            reason += " Runtime said: \(runtimeMessage.trimmingCharacters(in: .whitespaces))."
        }
        // Whatever the stub flushed before trapping is the closest thing to a
        // counterexample there is. It survives only because the stub sets
        // stdout unbuffered — `print` is block-buffered into a pipe.
        let flushed = pipeJoinedTail(of: output.stdout)
        if !flushed.isEmpty {
            reason += " Flushed before the trap: \(flushed)"
        }
        return reason
    }

    /// V1.52.B — build the `.error` detail string from the raw
    /// subprocess output. Cycle-48 measurement (`docs/
    /// calibration-cycle-48-findings.md`) hit 11 subprocess SIGABRTs
    /// (exit 6) with empty stdout — the trap reason printed by the
    /// Swift runtime lands on stderr, so the parse-error path now
    /// surfaces both streams. Stderr is appended only when non-empty
    /// so pre-cycle-48 cases (build-failure stderr already captured
    /// upstream as a different error path) don't gain noise.
    private static func parseErrorReason(
        from output: VerifierSubprocess.Output
    ) -> String {
        let stdoutSnippet = pipeJoinedTail(of: output.stdout)
        var reason = "verifier subprocess exited with code \(output.exitCode), "
            + "stdout (last 5 lines, pipe-joined): \(stdoutSnippet)"
        let stderrSnippet = pipeJoinedTail(of: output.stderr)
        if !stderrSnippet.isEmpty {
            reason += "; stderr (last 5 lines, pipe-joined): \(stderrSnippet)"
        }
        return reason
    }

    /// V1.52.B — return the last 5 lines of `stream`, pipe-joined,
    /// with each line truncated to 200 characters (ellipsis suffix on
    /// truncation). Empty input → empty output. Used for both stdout
    /// and stderr in the parse-error detail string.
    ///
    /// **Why per-line truncation.** A single multi-line build error
    /// can produce a 5-line tail where one line is several KB
    /// (template-instantiation stack traces). Capping per line keeps
    /// the JSON survey record tractable — the cycle-48 survey doc
    /// is already 10KB+ for 109 rows; an uncapped stderr field
    /// could push individual rows past 100KB.
    private static func pipeJoinedTail(of stream: String) -> String {
        let trimmed = stream.split(separator: "\n").map(String.init)
        let lastFive = trimmed.suffix(5).map { line -> String in
            if line.count > 200 {
                let prefix = line.prefix(200)
                return "\(prefix)…"
            }
            return line
        }
        return lastFive.joined(separator: " | ")
    }
}
