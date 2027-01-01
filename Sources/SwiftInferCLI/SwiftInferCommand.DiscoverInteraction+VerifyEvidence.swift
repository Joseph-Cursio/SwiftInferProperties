import Foundation
import SwiftInferCore

extension SwiftInferCommand.DiscoverInteraction {

    /// Cycle 112 — the verify-evidence consumer (the M9 join's read side).
    /// Loads `.swiftinfer/verify-evidence.json` (written by
    /// `verify-interaction`, cycle 111) and folds each measured outcome
    /// into the suggestion grade via `InteractionVerifyEvidenceScoring` —
    /// a `.measuredBothPass` lifts idempotence off `.likely`, a
    /// `.measuredDefaultFails` suppresses. Best-effort: a load/parse
    /// warning is surfaced via `diagnostics`, never fatal; an absent file
    /// yields an empty map and the suggestions pass through unchanged.
    ///
    /// Applied by the render path (`run` / `runPipeline`), by
    /// `--update-baseline` and by `drift-interaction`, which count a passed
    /// check alike: no family scores Strong without one, so drift on the
    /// score-derived tier could never warn (#870). Not applied inside
    /// `collectSuggestions`, because the two triages, `accept-interaction`
    /// and `index` take the tier before the check from it. Mirrors the
    /// algebraic `loadVerifyEvidenceMap` in `SwiftInferCommand`. File-split
    /// to keep the command file under the SwiftLint file-length cap.
    static func gradedByVerifyEvidence(
        _ suggestions: [InteractionInvariantSuggestion],
        workingDirectory: URL,
        diagnostics: any DiagnosticOutput
    ) -> [InteractionInvariantSuggestion] {
        let evidenceResult = VerifyEvidenceStore.load(startingFrom: workingDirectory)
        for warning in evidenceResult.warnings {
            diagnostics.writeDiagnostic("warning: \(warning)")
        }
        let evidenceByIdentity = Dictionary(
            evidenceResult.log.records.map { ($0.identityHash, $0) }
        ) { _, latest in latest }
        // The staleness gate's other half: what the subject looks like NOW.
        // Computed from the same `of(location:)` the producer stamped with, so
        // a match means the carrier's file is byte-identical modulo whitespace.
        return InteractionVerifyEvidenceScoring.applied(
            to: suggestions,
            evidenceByIdentity: evidenceByIdentity,
            currentFingerprintByIdentity: InteractionSubjectFingerprint.byIdentity(for: suggestions)
        )
    }
}
