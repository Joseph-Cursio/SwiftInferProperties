import Foundation
import SwiftInferCore

/// PROTOTYPE — closes the discover↔verify loop for MVVM view models. After
/// a view-model invariant is verified (emit → build → run → parse), this
/// writes a `VerifyEvidence` record keyed to the suggestion's identity, so
/// `discover-interaction`'s existing `gradedByVerifyEvidence` fold
/// (`InteractionVerifyEvidenceScoring`) promotes a `bothPass` past
/// `.possible` (idempotence → `.verified`) or suppresses a `defaultFails`
/// — the same join the reducer verify pipeline uses
/// (`VerifyInteractionPipeline.recordEvidence`). The only difference: the
/// MVVM verifier yields an algebraic `VerifyOutcome`, mapped here to a
/// `VerifyEvidenceOutcome` (reducer verify already produces the latter).
public enum ViewModelVerifyEvidence {

    /// One measured verdict: the suggestion it is about, what the run said, and
    /// how much of the action alphabet the run could drive.
    public struct Verdict: Sendable {
        public let suggestion: InteractionInvariantSuggestion
        public let outcome: VerifyOutcome
        public let coverage: ActionCoverage

        public init(
            suggestion: InteractionInvariantSuggestion,
            outcome: VerifyOutcome,
            coverage: ActionCoverage
        ) {
            self.suggestion = suggestion
            self.outcome = outcome
            self.coverage = coverage
        }

        /// A partial pass on a family whose `.possible` pin only full coverage lifts —
        /// the rule `InteractionVerifyEvidenceScoring` applies.
        var leavesPinInPlace: Bool {
            switch outcome {
            case .bothPass, .edgePassTrapped, .edgePassTimedOut: break
            case .edgeCaseAdvisory, .defaultFails, .error: return false
            }
            return suggestion.family.swiftProjectLintDeferral != nil && coverage.notFullyTried > 0
        }
    }

    /// `now` is injected (defaulting to the wall clock) so a test can pin the
    /// stamp — SwiftProjectLint's Non-Injected Nondeterminism rule. The stamp is
    /// persisted at whole-second `.iso8601` resolution, and two records tying on
    /// it are exactly what makes the log `merge` folds non-commutative (see
    /// `MergeAlgebraPropertyTests`).
    ///
    /// `coverage` has no default: this once recorded 0 excluded actions for every
    /// view model, so a partial pass could overrule the gated families' pin.
    public static func evidence(
        for suggestion: InteractionInvariantSuggestion,
        outcome: VerifyOutcome,
        coverage: ActionCoverage,
        now: Date = Date()
    ) -> VerifyEvidence {
        let mapped: VerifyEvidenceOutcome
        var disclosure = coverage.disclosure
        switch outcome {
        case .bothPass, .edgePassTrapped, .edgePassTimedOut:
            mapped = .measuredBothPass

        case .defaultFails:
            mapped = .measuredDefaultFails

        case .edgeCaseAdvisory:
            mapped = .measuredEdgeCaseAdvisory

        case .error:
            mapped = .measuredError
            // A verifier that didn't build explored nothing.
            disclosure = nil
        }
        return VerifyEvidence(
            identityHash: suggestion.identity.normalized,
            template: suggestion.family.rawValue,
            outcome: mapped,
            detail: ["MVVM view-model verify", disclosure].compactMap(\.self).joined(separator: " | "),
            capturedAt: now,
            swiftInferVersion: VerifyEvidenceRecorder.swiftInferVersion,
            // The gate for the cycle-135 overrule (cardinality / biconditional).
            excludedActionCount: coverage.notFullyTried,
            // The view model this verdict was measured against — see
            // `InteractionSubjectFingerprint` for why the subject is the file.
            subjectFingerprint: InteractionSubjectFingerprint.of(location: suggestion.reducerLocation)
        )
    }

    /// Best-effort upsert into `.swiftinfer/verify-evidence.json`. Returns
    /// any store warnings (mirrors `VerifyEvidenceRecorder.record`).
    @discardableResult
    public static func record(
        for suggestion: InteractionInvariantSuggestion,
        outcome: VerifyOutcome,
        coverage: ActionCoverage,
        packageRoot: URL
    ) -> [String] {
        VerifyEvidenceRecorder.record(
            evidence(for: suggestion, outcome: outcome, coverage: coverage),
            packageRoot: packageRoot
        )
    }

    /// Replace any verdict recorded for `suggestions`, whose check has since been judged unsound.
    /// Left in place it would keep promoting, or suppressing, an invariant nothing measured.
    ///
    /// Only a verdict on the code as it is now. One on other code is stale, or about a view model
    /// of the same name in another target, which shares its identity.
    static func withdraw(
        _ suggestions: [InteractionInvariantSuggestion],
        packageRoot: URL,
        now: Date = Date()
    ) -> (withdrawn: [InteractionInvariantSuggestion], warnings: [String]) {
        let measured = VerifyEvidenceStore.load(startingFrom: packageRoot).log.records
            .filter { $0.outcome != .architecturalCoveragePending }
        let withdrawn = suggestions.filter { suggestion in
            guard let record = measured.first(where: { $0.identityHash == suggestion.identity.normalized }),
                  let current = InteractionSubjectFingerprint.of(location: suggestion.reducerLocation) else {
                return false
            }
            return record.subjectFingerprint == current
        }
        let warnings = VerifyEvidenceRecorder.recordBatch(
            withdrawn.map {
                VerifyEvidence(
                    identityHash: $0.identity.normalized,
                    template: $0.family.rawValue,
                    outcome: .architecturalCoveragePending,
                    detail: "MVVM view-model verify | an earlier verdict was withdrawn: its check isn't made any more",
                    capturedAt: now,
                    swiftInferVersion: VerifyEvidenceRecorder.swiftInferVersion,
                    subjectFingerprint: InteractionSubjectFingerprint.of(location: $0.reducerLocation)
                )
            },
            packageRoot: packageRoot
        )
        return (withdrawn, warnings)
    }

    /// Batch upsert — one read-modify-write for a whole survey, mirroring
    /// `VerifyInteractionPipeline.recordEvidenceBatch`. The survey calls this
    /// once after collecting every outcome rather than recording per entry,
    /// so a parallel survey cannot lose one record to an interleaved
    /// read-modify-write of the shared store.
    @discardableResult
    public static func recordBatch(
        _ verdicts: [Verdict],
        packageRoot: URL
    ) -> [String] {
        guard !verdicts.isEmpty else { return [] }
        return VerifyEvidenceRecorder.recordBatch(
            verdicts.map { evidence(for: $0.suggestion, outcome: $0.outcome, coverage: $0.coverage) },
            packageRoot: packageRoot
        )
    }
}
