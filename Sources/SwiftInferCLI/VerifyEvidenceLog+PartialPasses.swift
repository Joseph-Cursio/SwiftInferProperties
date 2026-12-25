import SwiftInferCore

extension VerifyEvidenceLog {

    /// The `measured-bothPass` records, split by whether the run could try every action.
    ///
    /// Both halves carry the same outcome, so a consumer that filters on it alone presents a
    /// partial pass as a complete one. `index` is needed because a missing count means two things:
    /// an algebraic law has no actions to count, and an interaction record without one can't be
    /// shown to be complete.
    func passes(
        in index: IndexStore.Index
    ) -> (complete: [VerifyEvidence], partial: [VerifyEvidence]) {
        let interactionHashes = Set(
            index.interactionEntries.map { VerifyEvidenceRecorder.normalizedIdentityHash($0.identityHash) }
        )
        var complete: [VerifyEvidence] = []
        var partial: [VerifyEvidence] = []
        for record in records where record.outcome == .measuredBothPass {
            let hasActions = record.excludedActionCount != nil || interactionHashes.contains(record.identityHash)
            if !hasActions || record.triedEveryAction {
                complete.append(record)
            } else {
                partial.append(record)
            }
        }
        return (complete, partial)
    }
}

extension VerifyEvidence {
    /// What a partial pass left out, for a reader: `detail` names the actions when they were recorded.
    var partialPassNote: String {
        guard excludedActionCount != nil else {
            return "the run didn't record which actions it left out; re-run `swift-infer verify-interaction`"
        }
        return detail ?? "\(excludedActionCount ?? 0) action type(s) not fully tried"
    }
}
