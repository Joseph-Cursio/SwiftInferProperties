import Foundation
import SwiftInferCore

/// V2.0 M3.E.3 — parses the verifier subprocess's exit code + stdout
/// into one of the v1.42 five-category outcomes
/// (`VerifyEvidenceOutcome`). The mapping:
///
/// | Subprocess result                            | Outcome                       |
/// |---|---|
/// | exit code 0 + marker line "bothPass totalRuns=N clean=N" | `.measuredBothPass`            |
/// | exit code != 0 (Swift trap)                  | `.measuredDefaultFails` + a ``TrapOrigin`` |
/// | exit code 0 but no marker line               | `.measuredError`               |
/// | build failure (exit code != 0 from `swift build`) | `.architecturalCoveragePending` |
///
/// **Why exit code != 0 → `.measuredDefaultFails` for the runner
/// (but `.architecturalCoveragePending` for the build step).** A
/// non-zero exit from the verifier binary means a Swift trap fired —
/// the reducer panicked under some action sequence, which IS a real
/// signal that the property "reducer doesn't crash" is violated. A
/// non-zero exit from `swift build` means we couldn't even compile
/// the stub — the user's State / Action types don't satisfy the
/// reducer-verify shape (missing `init()`, non-`CaseIterable` Action,
/// etc.), which is the v1.42 `.architecturalCoveragePending` shape
/// "we couldn't run the measurement at all."
///
/// `.measuredEdgeCaseAdvisory` is intentionally unused at M3.0/M3.E
/// — curated edge-case action sequences ship at M5+.
public enum InteractionVerifyOutcomeParser {

    /// What actually killed the verifier process, for a non-zero exit.
    ///
    /// The table above collapses every trap into `.measuredDefaultFails`, and the
    /// note defending it — "the reducer panicked under some action sequence, which
    /// IS a real signal" — is sound for a **reducer**, which is total over its
    /// action alphabet by construction. It is not obviously sound for a carrier
    /// whose methods legitimately carry preconditions, where an unguarded random
    /// sequence can call one out of order and produce a trap that says nothing
    /// about the invariant under test.
    ///
    /// This records which of the two happened. **It deliberately does not change
    /// the outcome**: whether a subject-code trap should still count as a
    /// refutation is a calibration question, and answering it needs the split
    /// measured first. Changing the verdict in the same step would destroy the
    /// baseline the question is asked against.
    public enum TrapOrigin: String, Equatable, Sendable {
        /// stderr carries ``ActionSequenceStubEmitter/invariantViolationMarker`` —
        /// the harness's own check fired. The property is genuinely refuted.
        case invariantCheck
        /// The process reached at least one sequence and then trapped without the
        /// marker, so the trap came from the subject: its own `precondition`, a
        /// force-unwrap, an out-of-range index.
        case subjectCode
        /// Trapped before emitting any sequence marker (e.g. during generator
        /// construction), so there is nothing to attribute it to. Distinct from
        /// `.subjectCode` because the honest answer is "don't know", and folding
        /// the two would inflate whichever conclusion the split is meant to test.
        case unattributable
    }

    /// Fields are `var` so a fold can copy a result and change one: rebuilding it field by field
    /// once dropped `trapOrigin`, and no real refutation could reach "expected to hold".
    public struct Result: Equatable, Sendable {
        public var outcome: VerifyEvidenceOutcome
        public var totalRuns: Int?
        public var cleanRuns: Int?
        public var detail: String?
        /// V2.0 M8.D.1 — sequence index of the iteration that
        /// trapped, recovered from the stub's stderr trace marker.
        /// `nil` for clean runs, build failures, or non-default-fail
        /// outcomes; also `nil` if the stub trapped before writing
        /// the first marker (e.g., a crash in generator construction).
        public var failingSequenceIndex: Int?

        /// Cycle 136 — which Action cases the run explored, and which it
        /// left out (Phase B non-constructible composition cases) or tried
        /// only in part. `nil` = not yet stamped
        /// (pre-`foldPartialExplorationDisclosure`). Its count is carried into
        /// `VerifyEvidence.excludedActionCount` so the discover-side fold can
        /// gate the cycle-135 Finding-G pin-overrule on full coverage.
        public var coverage: ActionCoverage?

        /// `0` = full coverage; `nil` = not yet stamped.
        public var excludedActionCount: Int? { coverage?.notFullyTried }

        /// Set only when `outcome` came from a non-zero exit; `nil` otherwise.
        public var trapOrigin: TrapOrigin?

        public init(
            outcome: VerifyEvidenceOutcome,
            totalRuns: Int? = nil,
            cleanRuns: Int? = nil,
            detail: String? = nil,
            failingSequenceIndex: Int? = nil,
            coverage: ActionCoverage? = nil,
            trapOrigin: TrapOrigin? = nil
        ) {
            self.outcome = outcome
            self.totalRuns = totalRuns
            self.cleanRuns = cleanRuns
            self.detail = detail
            self.failingSequenceIndex = failingSequenceIndex
            self.coverage = coverage
            self.trapOrigin = trapOrigin
        }
    }

    /// V2.0 M3.E.3 / M8.D.1 — parse the binary-run leg of the
    /// pipeline. Called after `VerifierSubprocess.runSwiftBuild`
    /// returned a non-error exit code (build step succeeded), so
    /// `binaryExitCode == 0` here means "ran cleanly, marker
    /// expected." Non-zero exit code means a trap; M8.D.1 also
    /// scans stderr for the last `TRACE-CURRENT-SEQ:` line so the
    /// caller can replay just the failing sequence.
    public static func parseRunOutput(
        binaryExitCode: Int32,
        stdout: String,
        stderr: String = ""
    ) -> Result {
        if binaryExitCode != 0 {
            let failingIndex = extractFailingSequenceIndex(from: stderr)
            // Cycle 110 (Blocker B) — distinguish a genuine reducer trap
            // from a *launch* failure. The stub writes a `TRACE-CURRENT-SEQ:`
            // line at the start of every iteration, so a real trap always
            // leaves at least one; a dynamic-loader failure (e.g. an
            // unresolved `Testing.framework`) crashes before `main` runs,
            // leaving none + a dyld signature on stderr. Misclassifying the
            // latter as `.measuredDefaultFails` would falsely "fail" a valid
            // property and poison a measured-evidence run, so route it to
            // `.measuredError`.
            if failingIndex == nil, looksLikeLaunchFailure(stderr) {
                return Result(
                    outcome: .measuredError,
                    detail: "verifier failed to launch (dynamic loader) before running "
                        + "any sequence — not a reducer trap. Exit code \(binaryExitCode)."
                )
            }
            let indexDetail = failingIndex.map { " at sequence index \($0)" } ?? ""
            let origin = attributeTrap(stderr: stderr, failingIndex: failingIndex)
            return Result(
                outcome: .measuredDefaultFails,
                detail: "verifier exited with code \(binaryExitCode)\(indexDetail) "
                    + "— \(trapDescription(origin))",
                failingSequenceIndex: failingIndex,
                trapOrigin: origin
            )
        }
        guard let parsed = extractMarker(from: stdout) else {
            return Result(
                outcome: .measuredError,
                detail: "verifier exited cleanly but did not emit the expected outcome marker"
            )
        }
        // Marker present + exit code 0 = bothPass.
        return Result(
            outcome: .measuredBothPass,
            totalRuns: parsed.totalRuns,
            cleanRuns: parsed.cleanRuns,
            detail: "totalRuns=\(parsed.totalRuns) clean=\(parsed.cleanRuns)"
        )
    }

    /// V2.0 M3.E.3 — parse the build leg. A non-zero `swift build`
    /// exit code means the synthesized stub didn't compile against
    /// the user's module — typically a missing `State()` no-arg init
    /// or a non-`CaseIterable` Action. Surface as
    /// `.architecturalCoveragePending` with the last few lines of
    /// stderr in `detail` so the caller can render a helpful error.
    public static func parseBuildFailure(
        buildExitCode: Int32,
        stderr: String
    ) -> Result {
        let snippet = lastLines(stderr, count: 8)
        return Result(
            outcome: .architecturalCoveragePending,
            detail: "swift build failed with exit code \(buildExitCode). "
                + "Last lines of stderr:\n\(snippet)"
        )
    }

    // MARK: - Internals

    /// Attribute a non-zero exit to the harness's own invariant check or to the
    /// subject's code.
    ///
    /// The marker is the only positive evidence available, so its **absence** is
    /// never read as proof of a subject trap on its own — that would make a
    /// harness that forgot to emit the marker look like a corpus full of
    /// subject-code traps, which is exactly the conclusion this split exists to
    /// test. A trap is attributed to the subject only when the process is known
    /// to have reached a sequence (`failingIndex != nil`); otherwise it stays
    /// `.unattributable`.
    static func attributeTrap(stderr: String, failingIndex: Int?) -> TrapOrigin {
        if stderr.contains(ActionSequenceStubEmitter.invariantViolationMarker) {
            return .invariantCheck
        }
        return failingIndex == nil ? .unattributable : .subjectCode
    }

    /// The `detail` clause for each attribution. Rendered, so it says what is
    /// known rather than implying more.
    static func trapDescription(_ origin: TrapOrigin) -> String {
        switch origin {
        case .invariantCheck:
            return "the invariant check trapped — property refuted"

        case .subjectCode:
            return "trap in the subject's own code, not the invariant check "
                + "(may be an artifact of an unguarded action sequence)"

        case .unattributable:
            return "trapped before reaching any sequence — cause unattributed"
        }
    }

    /// Cycle 110 (Blocker B) — does stderr carry a dynamic-loader
    /// (`dyld`) failure signature? Used to tell a launch failure (the
    /// binary never started) from a reducer trap (the binary ran and
    /// trapped mid-sequence).
    static func looksLikeLaunchFailure(_ stderr: String) -> Bool {
        let signatures = [
            "Library not loaded:",
            "dyld[",
            "image not found",
            "Symbol not found:",
            "no LC_RPATH",
        ]
        return signatures.contains { stderr.contains($0) }
    }

    struct MarkerFields: Equatable {
        let totalRuns: Int
        let cleanRuns: Int
    }

    /// Look for the `INTERACTION-VERIFY-OUTCOME: bothPass totalRuns=N clean=K`
    /// marker line and extract `(N, K)`. Pure; no I/O. Returns `nil`
    /// when the marker is absent or the trailing numerics don't parse.
    static func extractMarker(from stdout: String) -> MarkerFields? {
        let prefix = ActionSequenceStubEmitter.cleanOutcomeMarker
        for rawLine in stdout.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(prefix) else { continue }
            let rest = String(line.dropFirst(prefix.count))
            // Expect " totalRuns=<N> clean=<K>"
            let parts = rest.split(separator: " ").filter { !$0.isEmpty }
            var totalRuns: Int?
            var cleanRuns: Int?
            for part in parts {
                if let value = parseAssign(part, key: "totalRuns") {
                    totalRuns = value
                } else if let value = parseAssign(part, key: "clean") {
                    cleanRuns = value
                }
            }
            if let totalRuns, let cleanRuns {
                return MarkerFields(totalRuns: totalRuns, cleanRuns: cleanRuns)
            }
        }
        return nil
    }

    /// `"totalRuns=1024"` → `1024` when `key == "totalRuns"`; `nil`
    /// for any mismatch.
    private static func parseAssign(_ token: Substring, key: String) -> Int? {
        guard token.hasPrefix("\(key)=") else { return nil }
        let valuePart = token.dropFirst(key.count + 1)
        return Int(valuePart)
    }

    /// Tail `n` lines of `text` joined by newlines; useful for surfacing
    /// the most recent stderr lines from a build failure without
    /// dumping the entire `swift build` log.
    static func lastLines(_ text: String, count: Int) -> String {
        text.split { $0 == "\n" || $0 == "\r" }
            .suffix(count)
            .joined(separator: "\n")
    }

    /// V2.0 M8.D.1 — scan stderr for the last
    /// `TRACE-CURRENT-SEQ: <i>` line and return `<i>`. The stub
    /// prints one such line before each generator step; on trap,
    /// the last successfully written line tells the pipeline which
    /// sequence index trapped (it had begun the iteration but didn't
    /// reach the next iteration's marker). Returns `nil` when no
    /// marker is present — e.g., the stub trapped before the first
    /// iteration, or no stderr was captured.
    static func extractFailingSequenceIndex(from stderr: String) -> Int? {
        let prefix = ActionSequenceStubEmitter.traceCurrentSequenceMarker
        var last: Int?
        for rawLine in stderr.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(prefix) else { continue }
            let rest = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if let value = Int(rest) {
                last = value
            }
        }
        return last
    }
}
