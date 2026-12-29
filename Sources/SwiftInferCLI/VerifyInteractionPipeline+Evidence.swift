import Foundation
import SwiftInferCore

/// Cycle 120 — evidence-recording leg of `VerifyInteractionPipeline`,
/// split out of the main file so the core enum body stays under
/// SwiftLint's `type_body_length` cap (mirrors the
/// `ActionSequenceStubEmitter+Types` split).
///
/// Two write paths share one record builder (`makeEvidence`):
///   - `recordEvidence` — single upsert, the single-shot
///     `verify-interaction` / `accept-check-interaction` path (cycle 111).
///   - `recordEvidenceBatch` — one read-modify-write over many records,
///     the survey path. Decoupling recording from `runWithInvariant`'s
///     hot loop (via the `persistEvidence: false` gate) is what makes a
///     *parallel* `--all` survey race-free: concurrent verifies no longer
///     each read-modify-write the shared JSON store; the survey collects
///     every outcome and writes once after the fan-out joins (milestone 3).
extension VerifyInteractionPipeline {

    /// Cycle 111 — best-effort upsert of one interaction-verify outcome
    /// into the shared `.swiftinfer/verify-evidence.json` store. The
    /// identity is the invariant's already-normalized hash (16-char
    /// uppercase hex, no `0x`) — the exact join key the discover-side
    /// consumer looks up via `suggestion.identity.normalized`. The
    /// parsed result's `outcome` is already a `VerifyEvidenceOutcome`,
    /// so no mapping is needed (unlike the algebraic `VerifyOutcome`).
    static func recordEvidence(
        invariant: InteractionInvariantSuggestion,
        result: InteractionVerifyOutcomeParser.Result,
        workingDirectory: URL
    ) {
        let packageRoot = findPackageRoot(startingFrom: workingDirectory) ?? workingDirectory
        let warnings = VerifyEvidenceRecorder.record(
            makeEvidence(invariant: invariant, result: result),
            packageRoot: packageRoot
        )
        emit(warnings)
    }

    /// Cycle 120 — best-effort upsert of a *batch* of interaction-verify
    /// outcomes in a single read-modify-write. The survey calls this once,
    /// after collecting every identity's outcome, instead of recording
    /// per-call inside `runWithInvariant` (which it now suppresses via
    /// `persistEvidence: false`). One write means concurrent verifies in a
    /// parallel survey can't lose each other's record to an interleaved
    /// read-modify-write of the shared store.
    static func recordEvidenceBatch(
        _ outcomes: [(invariant: InteractionInvariantSuggestion,
                       result: InteractionVerifyOutcomeParser.Result)],
        workingDirectory: URL
    ) {
        guard !outcomes.isEmpty else { return }
        let packageRoot = findPackageRoot(startingFrom: workingDirectory) ?? workingDirectory
        let batch = outcomes.map { makeEvidence(invariant: $0.invariant, result: $0.result) }
        emit(VerifyEvidenceRecorder.recordBatch(batch, packageRoot: packageRoot))
    }

    /// Shared record builder — single source of truth for the persisted
    /// shape so the single + batch paths write identically.
    /// `now` is injected (defaulting to the wall clock) so a test can pin the
    /// stamp. Flagged by SwiftProjectLint's Non-Injected Nondeterminism rule:
    /// "`Date()` makes this code unpredictable, so a property-based test can't
    /// pin the value or reproduce a failure." That is not hypothetical here —
    /// these stamps are persisted at whole-second `.iso8601` resolution, and
    /// two records that tie on the stamp are exactly what makes the log
    /// `merge` folds non-commutative (see `MergeAlgebraPropertyTests`).
    static func makeEvidence(
        invariant: InteractionInvariantSuggestion,
        result: InteractionVerifyOutcomeParser.Result,
        now: Date = Date()
    ) -> VerifyEvidence {
        VerifyEvidence(
            identityHash: invariant.identity.normalized,
            template: invariant.family.rawValue,
            outcome: result.outcome,
            detail: result.detail,
            capturedAt: now,
            swiftInferVersion: VerifyEvidenceRecorder.swiftInferVersion,
            excludedActionCount: result.excludedActionCount,
            // Stamp the carrier this verdict was measured against, so a later
            // `discover-interaction` can tell whether the reducer still is what
            // it was. Nil (an unreadable subject) is recorded as nil and read
            // back as "cannot validate" — never as "valid".
            subjectFingerprint: InteractionSubjectFingerprint.of(location: invariant.reducerLocation)
        )
    }

    private static func emit(_ warnings: [String]) {
        for warning in warnings {
            FileHandle.standardError.write(Data("warning: \(warning)\n".utf8))
        }
    }

    /// Cycle 125 (Phase B, guardrail #1) + cycle 136 — two jobs:
    ///
    ///   1. **Disclosure.** Fold what the run left out, or sent in one form
    ///      only, into the verdict `detail` so it rides through to the evidence
    ///      record + render. No note at full coverage.
    ///   2. **Coverage stamp.** Stamp `coverage` on every result so the
    ///      discover-side fold can gate the cycle-135 Finding-G pin-overrule
    ///      on *full* coverage. `ActionCoverage.init(of:family:alphabet:)`
    ///      says what counts as full.
    static func foldPartialExplorationDisclosure(
        _ result: InteractionVerifyOutcomeParser.Result,
        coverage: ActionCoverage
    ) -> InteractionVerifyOutcomeParser.Result {
        var folded = result
        folded.coverage = coverage
        if let note = coverage.disclosure {
            folded.detail = result.detail.map { "\($0) | \(note)" } ?? note
        }
        return folded
    }

    /// TestStore Trace Mining (Slice 2) — append a replay-then-extend note to
    /// the verdict `detail` so the evidence record + render disclose that
    /// developer-authored orderings were checked ahead of random generation
    /// (explainability, PRD §4.5). No-op when nothing was mined
    /// (`seedTraceCount == 0`) — preserves the un-mined verdict text exactly.
    static func foldSeedTraceDisclosure(
        _ result: InteractionVerifyOutcomeParser.Result,
        seedTraceCount: Int
    ) -> InteractionVerifyOutcomeParser.Result {
        guard seedTraceCount > 0 else {
            return result
        }
        let noun = seedTraceCount == 1 ? "trace" : "traces"
        let note = "replay-then-extend: checked \(seedTraceCount) developer-authored "
            + "\(noun) before random generation"
        var folded = result
        folded.detail = result.detail.map { "\($0) | \(note)" } ?? note
        return folded
    }

    /// Why `candidate` isn't called, or `nil` when it can be. If a call written for another reducer builds,
    /// it runs some other function of the name. `isImported` is `false` when the module's sources are
    /// compiled in, where `internal` code is visible. A TCA body is run through an instance of its type.
    static func uncallableReducer(
        _ candidate: ReducerCandidate, isImported: Bool
    ) -> InteractionVerifyOutcomeParser.Result? {
        guard candidate.carrierKind != .tca else { return nil }
        let reason: String
        if candidate.isInstanceMethod {
            reason = "it is an instance method, and the program has no `\(candidate.enclosingTypeName ?? "instance")`"
        } else if isImported, !candidate.isPublicWithoutInstance {
            reason = "it isn't public, or a type around it isn't, and the program imports the module"
        } else if candidate.mayBePassedOver {
            reason = "Swift could run another `\(candidate.functionName)` instead (this one is hidden, conditional or "
                + "in a generic type, or a variable has its name)"
        } else {
            return nil
        }
        return InteractionVerifyOutcomeParser.Result(
            outcome: .architecturalCoveragePending,
            detail: "the generated program can't call `\(candidate.qualifiedName)`: \(reason)"
        )
    }
}
