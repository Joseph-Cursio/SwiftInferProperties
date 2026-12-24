import SwiftInferCore
import SwiftInferTemplates

/// Which checks a view model gets, before any of them runs.
extension ViewModelVerifyInteractionSurvey {

    /// Run a predicate, or say why there is none to run.
    enum CheckAction: Equatable {
        case verify(predicate: String, exercisedWhen: String?)
        case skip(reason: String)
    }

    /// One invariant a candidate exposes, and what to do about it.
    struct FamilyCheck: Equatable {
        let family: String
        var subject: String?
        let action: CheckAction
    }

    /// The checks a candidate exposes. A family that doesn't apply is omitted.
    ///
    /// One entry per selection, count and flag, so a model with `selectedAlbumID` and
    /// `selectedTrackID` can't pass, or stay silent about a failure, on the strength of one.
    ///
    /// `identifiable` is required, with no default: without one
    /// `ViewModelRefintResolver` ignores a selected ID, and this survey once left
    /// it out and said nothing (#756).
    static func familyChecks(
        for candidate: ViewModelCandidate,
        identifiable: IdentifiableResolver
    ) -> [FamilyCheck] {
        let refint = ViewModelRefintResolver.checks(candidate, identifiable: identifiable).map { check in
            switch check {
            case let .check(resolved):
                FamilyCheck(
                    family: "referential-integrity",
                    subject: resolved.selectionField,
                    action: .verify(predicate: resolved.predicate, exercisedWhen: resolved.exercisedWhen)
                )

            case let .declined(selectionField, reason):
                FamilyCheck(
                    family: "referential-integrity",
                    subject: selectionField,
                    action: .skip(reason: reason)
                )
            }
        }
        // The analyzer proposes an invariant for every selection beside a list. One the resolver has
        // no check for still gets a row, or the reader is promised a result that never comes.
        // Seeded with what has a row, so a field declared in two `#if` branches gets one.
        var listed = Set(refint.compactMap(\.subject))
        let selections = ViewModelInteractionAnalyzer.analyze(candidate)
            .filter { $0.family == .referentialIntegrity }
            .compactMap(\.subjects.first)
        let unchecked = selections.filter { listed.insert($0).inserted }.map { selection in
            FamilyCheck(
                family: "referential-integrity",
                subject: selection,
                action: .skip(
                    reason: "\(candidate.typeName): '\(selection)' isn't an ID, nor an optional or a "
                        + "collection drawn from a non-optional list beside it"
                )
            )
        }
        let cardinality = ViewModelCardinalityResolver.resolve(candidate).map {
            FamilyCheck(family: "cardinality", action: .verify(predicate: $0, exercisedWhen: nil))
        }
        let biconditional = ViewModelBiconditionalResolver.checks(candidate).map {
            FamilyCheck(
                family: "biconditional", subject: $0.flag,
                action: .verify(predicate: $0.predicate, exercisedWhen: nil)
            )
        }
        let conservation = ViewModelConservationResolver.checks(candidate).map { check in
            FamilyCheck(
                family: "conservation", subject: check.counter,
                action: check.predicate.map { .verify(predicate: $0, exercisedWhen: nil) } ?? .skip(
                    reason: "\(candidate.typeName): '\(check.counter)' names none of "
                        + "\(check.collections.joined(separator: ", ")), so there is no telling which one it counts"
                )
            )
        }
        return refint + unchecked + [cardinality].compactMap(\.self) + biconditional + conservation
    }
}
