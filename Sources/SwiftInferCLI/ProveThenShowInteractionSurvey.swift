import Foundation
import SwiftInferCore
import SwiftInferTemplates

/// The rows of `prove-then-show --surface interaction`: reducers from `VerifyInteractionSurvey`,
/// view models from `ViewModelVerifyInteractionSurvey`. Each survey runs, and records evidence for,
/// only the carriers it can verify.
enum ProveThenShowInteractionSurvey {

    /// `warnings` is for stderr: evidence that couldn't be stored, and verdicts with no row.
    struct Outcome {
        var entries: [VerifyInteractionSurvey.Entry]
        var warnings: [String] = []
    }

    /// `viewModelRunner` is injected for tests; `nil` builds against the package.
    static func collect(
        target: String,
        familyFilter: String?,
        workingDirectory: URL,
        userModuleName: String,
        maxParallel: Int,
        viewModelRunner: ViewModelVerifyInteractionPipeline.VerifyRunner? = nil
    ) async throws -> Outcome {
        let family = try VerifyInteractionSurvey.parseFamily(familyFilter)
        let entries = try await VerifyInteractionSurvey.collectEntries(
            targets: [target],
            familyFilter: familyFilter,
            workingDirectory: workingDirectory,
            userModuleName: userModuleName,
            maxParallel: maxParallel
        )
        let packageRoot = VerifyInteractionPipeline
            .findPackageRoot(startingFrom: workingDirectory) ?? workingDirectory
        guard let survey = try ViewModelVerifyInteractionSurvey.surveyLive(
            sourceDirectory: workingDirectory.appendingPathComponent("Sources").appendingPathComponent(target),
            userModuleName: userModuleName,
            packageRoot: packageRoot,
            workdirRoot: packageRoot,
            runner: viewModelRunner,
            family: family
        ) else { return Outcome(entries: entries) }

        let results = viewModelResults(survey)
        let rowless = survey.folded.unpairable.filter { $0.matches == 0 }.map {
            "\($0.typeName).\($0.family) was measured, but discover lists no such invariant, so it has no row"
        }
        return Outcome(
            entries: entries.map { entry in
                results[entry.suggestion.identity].map { .init(suggestion: entry.suggestion, result: $0) }
                    ?? entry
            },
            warnings: survey.warnings + rowless
        )
    }

    /// What the view-model survey found, for every suggestion about a view model it saw.
    static func viewModelResults(
        _ survey: ViewModelVerifyInteractionSurvey.LiveSurvey
    ) -> [SuggestionIdentity: InteractionVerifyOutcomeParser.Result] {
        var results: [SuggestionIdentity: InteractionVerifyOutcomeParser.Result] = [:]
        let byName = Dictionary(survey.candidates.map { ($0.typeName, $0) }) { first, _ in first }
        for candidate in survey.candidates {
            for suggestion in ViewModelInteractionAnalyzer.suggestions(for: candidate, firstSeenAt: Date()) {
                results[suggestion.identity] = .init(
                    outcome: .architecturalCoveragePending,
                    detail: VerifyInteractionSurvey.noViewModelCheck(for: suggestion.family)
                )
            }
        }
        for entry in survey.entries {
            guard let candidate = byName[entry.typeName] else { continue }
            let subjects = ViewModelVerifyInteractionSurvey.suggestions(
                checkedBy: entry, of: candidate, firstSeenAt: Date()
            )
            var outcome = VerifyEvidenceOutcome.architecturalCoveragePending
            let reason: String
            switch entry.result {
            case let .skipped(why):
                reason = why

            case let .failed(why):
                outcome = .measuredError
                reason = why

            case .ran:
                reason = "one of \(subjects.count) \(entry.family) invariants was measured, "
                    + "and the run doesn't say which"
            }
            for subject in subjects {
                results[subject.identity] = .init(outcome: outcome, detail: reason)
            }
        }
        for verdict in survey.folded.paired {
            results[verdict.suggestion.identity] = result(for: verdict)
        }
        return results
    }

    private static func result(
        for verdict: ViewModelVerifyEvidence.Verdict
    ) -> InteractionVerifyOutcomeParser.Result {
        let recorded = ViewModelVerifyEvidence.evidence(
            for: verdict.suggestion, outcome: verdict.outcome, coverage: verdict.coverage
        )
        var result = InteractionVerifyOutcomeParser.Result(
            outcome: recorded.outcome, detail: recorded.detail, coverage: verdict.coverage
        )
        switch verdict.outcome {
        case let .defaultFails(failure):
            result.failingSequenceIndex = failure.trial
            // This verifier reports a failure only from its own check; a trap is an error.
            result.trapOrigin = .invariantCheck

        case let .error(reason):
            // A failed build carries its whole log.
            result.detail = InteractionVerifyOutcomeParser.lastLines(reason, count: 8)

        case .bothPass, .edgeCaseAdvisory, .edgePassTrapped, .edgePassTimedOut:
            break
        }
        return result
    }
}
