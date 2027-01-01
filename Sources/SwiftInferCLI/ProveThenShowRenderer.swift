import Foundation
import SwiftInferCore

/// V1.144 — the "show" half of prove-then-show. Classifies live survey records
/// into four honest buckets so a low-confidence `Possible` pick that *passed*
/// an executed test surfaces, a proposed property that execution *disproved*
/// is dropped, and — crucially — the picks that could NOT be tested are
/// separated out so an unverifiable carrier is never mistaken for a pass.
///
/// V1.148 — surface-agnostic: a row-based core renders both the algebraic
/// survey (`verify --all-from-index`) and the interaction survey
/// (`verify-interaction --all`), which share the 5-outcome vocabulary.
enum ProveThenShowRenderer {

    /// One classified row, surface-agnostic.
    struct Row: Equatable {
        let outcome: VerifyEvidenceOutcome
        let sortKey: String
        let label: String
        /// For disproven rows — a counterexample / failing witness.
        let counterexample: String?
        /// For unverifiable / inconclusive rows — the outcome detail.
        let detail: String?
        /// Pre-verify tier, when the caller could supply one. Drives the
        /// expected-to-hold split; `nil` leaves a refutation in DISPROVEN, which
        /// is the conservative direction.
        var tier: Tier?
        /// How much of the subject's input space the run explored.
        var coverage: RefutedExpectation.Coverage = .notApplicable
        /// What the refutation is known to have been caused by.
        var attribution: RefutedExpectation.Attribution = .notApplicable
        /// For proven rows — the actions the run never tried in full, or `nil` when it tried them all.
        var partialNote: String?
    }

    // MARK: - Algebraic surface

    /// `tiers` maps a record's identity hash to its **pre-verify** tier, for a record that
    /// doesn't carry its own. Optional so every existing caller keeps compiling; without
    /// either, a row can't reach EXPECTED TO HOLD, which is the conservative direction — a
    /// refutation stays in DISPROVEN rather than being promoted on missing information.
    static func render(
        _ records: [SwiftInferCommand.Verify.SurveyRecord],
        tiers: [String: Tier] = [:]
    ) -> String {
        guard !records.isEmpty else {
            return "No picks to verify — the target has no suggestion, or none from the --template given.\n"
        }
        let copies = Dictionary(grouping: records, by: \.identityHash)
        return renderRows(records.map { record in
            // The record's own first: `tiers` has one tier for a law that two targets can each state.
            let tier = record.tier.flatMap { Tier(rawValue: $0.lowercased()) } ?? tiers[record.identityHash]
            let isAlone = copies[record.identityHash]?.count == 1
            return algebraicRow(record, tier: tier, target: isAlone ? nil : record.target)
        })
    }

    private static func algebraicRow(
        _ record: SwiftInferCommand.Verify.SurveyRecord,
        tier: Tier?,
        target: String?
    ) -> Row {
        Row(
            outcome: VerifyEvidenceRecorder.evidenceOutcome(for: record.outcome),
            sortKey: "\(record.carrier ?? "")\u{1}\(record.primaryFunctionName)\u{1}\(record.templateName)",
            label: "\(record.carrier ?? "(free)")  \(record.templateName)  \(record.primaryFunctionName)"
                + (target.map { "  (\($0))" } ?? ""),
            counterexample: record.shrunkCounterexample ?? record.counterexample,
            detail: oneLine(record.outcomeDetail),
            tier: tier,
            // The algebraic surface has no action space to under-explore; §2.3 of the
            // scope note records that inheriting the interaction clause here would reject
            // every algebraic refutation, the four confirmed defects included.
            coverage: .notApplicable
        )
    }

    // MARK: - Interaction surface

    static func render(interactionEntries entries: [VerifyInteractionSurvey.Entry]) -> String {
        guard !entries.isEmpty else {
            return "No interaction identities to verify — none discovered in the target. "
                + "Run `swift-infer discover-interaction --target <X> --include-possible` to see them.\n"
        }
        return renderRows(entries.map(interactionRow))
    }

    private static func interactionRow(_ entry: VerifyInteractionSurvey.Entry) -> Row {
        let suggestion = entry.suggestion
        return Row(
            outcome: entry.result.outcome,
            sortKey: "\(suggestion.family.rawValue)\u{1}\(suggestion.reducerQualifiedName)",
            label: "\(suggestion.family.rawValue)  \(suggestion.reducerQualifiedName)",
            counterexample: entry.result.failingSequenceIndex.map { index in
                ["failing action-sequence #\(index)", entry.result.coverage?.defaultsNote]
                    .compactMap(\.self).joined(separator: ", ")
            },
            detail: oneLine(entry.result.detail),
            tier: suggestion.tier,
            coverage: entry.result.coverage?.leftOutActions == false ? .full : .partial,
            // The interaction surface's soundness clause, and the reason it can have one:
            // `TrapOrigin` already separates "the check fired" from "the subject fell
            // over", so an artifact never reaches a section headed "read these first".
            // The algebraic surface needs no equivalent — its outcome partition does the
            // same work, since a trap there is `measuredError`.
            attribution: attribution(of: entry.result.trapOrigin),
            partialNote: entry.result.coverage?.disclosure
        )
    }

    /// `TrapOrigin` is `nil` unless the outcome came from a non-zero exit, which for
    /// `measuredDefaultFails` it always did — so a `nil` here means the row is not a
    /// refutation and the value is never consulted. Mapped rather than reused directly to
    /// keep Core free of a CLI type.
    private static func attribution(
        of origin: InteractionVerifyOutcomeParser.TrapOrigin?
    ) -> RefutedExpectation.Attribution {
        switch origin {
        case .invariantCheck: return .propertyViolation
        case .subjectCode: return .subjectTrap
        case .unattributable, nil: return .unknown
        }
    }

    /// Collapse a multi-line detail (e.g. a build-failure stderr snippet) to a
    /// single line so the row stays one line.
    private static func oneLine(_ detail: String?) -> String? {
        guard let detail else { return nil }
        let collapsed = detail
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return collapsed.isEmpty ? nil : collapsed
    }

    // MARK: - Shared core

    private static func renderRows(_ rows: [Row]) -> String {
        let proven = rows.filter { $0.outcome == .measuredBothPass }
        // The refutations split in two. EXPECTED TO HOLD is a VISIBILITY class, not a
        // verdict about the code: §11 measured that no static signal separates "the guess
        // was wrong" from "the code is wrong", so the section states both readings and
        // picks neither.
        let refuted = rows.filter { $0.outcome == .measuredDefaultFails }
        let expectedToHold = refuted.filter {
            RefutedExpectation.statesAFork(
                tier: $0.tier, hasCounterexample: $0.counterexample != nil,
                coverage: $0.coverage, attribution: $0.attribution
            )
        }
        let disproven = refuted.filter {
            !RefutedExpectation.statesAFork(
                tier: $0.tier, hasCounterexample: $0.counterexample != nil,
                coverage: $0.coverage, attribution: $0.attribution
            )
        }
        let unverifiable = rows.filter { $0.outcome == .architecturalCoveragePending }
        let inconclusive = rows.filter {
            $0.outcome == .measuredEdgeCaseAdvisory || $0.outcome == .measuredError
        }

        let partial = proven.filter { $0.partialNote != nil }.count
        let partialTally = partial == 0 ? "" : " (\(partial) partial)"

        var lines = [firstLine(rows), ""]
        lines.append(
            "  Proven \(proven.count)\(partialTally) · Expected-to-hold \(expectedToHold.count) "
                + "· Disproven \(disproven.count) · Unverifiable \(unverifiable.count) "
                + "· Inconclusive \(inconclusive.count)"
        )
        lines.append("")
        lines += section(
            "PROVEN — surface these (verified by an executed property test)",
            proven, marker: "✓", showPartialNote: true
        )
        lines += expectedToHoldSection(expectedToHold)
        lines += section(
            "DISPROVEN — a low-confidence guess that execution refuted, or a stronger one for the reason on its row",
            disproven, marker: "✗", showCounterexample: true
        )
        lines += section(
            // The parenthetical used to read "(no generator for the carrier)", naming one of
            // six causes — measured at 1 of 18 rows on the subject that caught it. The
            // heading now states what the bucket MEANS; the causes are counted below it.
            "UNVERIFIABLE — NOT tested, NOT a pass (the law never ran)",
            unverifiable, marker: "?", showDetail: true
        )
        lines += section(
            "INCONCLUSIVE — edge-case advisory or tooling error",
            inconclusive, marker: "·", showDetail: true
        )
        if !unverifiable.isEmpty {
            lines += GenHookHint.lines(details: unverifiable.map(\.detail))
            lines.append("")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A pick was tested when its run gave an answer (#881). An error gave none: the build failed, or
    /// the run trapped or ran out of time before it reached a verdict.
    private static func firstLine(_ rows: [Row]) -> String {
        let tested = rows.filter { $0.outcome != .architecturalCoveragePending && $0.outcome != .measuredError }
        return "Prove-then-show — \(tested.count) of \(rows.count) pick(s) tested"
    }

    /// The EXPECTED TO HOLD section, which differs from the others in one way that is the
    /// whole point: it renders **two readings** and does not choose.
    ///
    /// A section that said "suspected bug" would be wrong for a path join that never
    /// commuted; a section that stayed silent would be wrong for a merge fold that owes
    /// commutativity and does not deliver it. Both cases are measured, at the same tier,
    /// in `fixtures/planted-defect-arm`.
    private static func expectedToHoldSection(_ rows: [Row]) -> [String] {
        guard !rows.isEmpty else { return [] }
        var lines = [
            "EXPECTED TO HOLD, AND DOES NOT — read these first "
                + "(a high-confidence pick that execution refuted)",
        ]
        for row in rows.sorted(by: { $0.sortKey < $1.sortKey }) {
            var line = "  ! \(row.label)"
            if let example = row.counterexample {
                line += "   [counterexample: \(VerifyResultRenderer.displayValue(example))]"
            }
            lines.append(line)
        }
        lines.append("")
        lines.append("  Two readings, and this tool cannot choose between them:")
        for (index, reading) in RefutedExpectation.readings.enumerated() {
            lines.append("    \(index + 1). \(reading)")
        }
        lines.append("  \(RefutedExpectation.disclaimer)")
        lines.append("")
        return lines
    }

    /// Why a pick strong enough for EXPECTED TO HOLD is in DISPROVEN instead, or `nil` for a
    /// low-confidence one.
    private static func whyNotExpectedToHold(_ row: Row) -> String? {
        guard let tier = row.tier, Tier.atLeastAsProminentAs(.likely).contains(tier) else { return nil }
        let pick = "a \(tier.label) pick, but"
        switch row.attribution {
        case .subjectTrap:
            return "\(pick) the run stopped in the subject's own code, not in the check"

        case .unknown:
            return "\(pick) nothing says whether it was the check that stopped the run"

        case .propertyViolation, .notApplicable:
            break
        }
        guard row.counterexample != nil else { return "\(pick) the run named no failing input" }
        guard row.coverage == .partial else { return nil }
        return "\(pick) from a \(row.partialNote ?? "run that didn't record which actions it left out")"
    }

    private static func section(
        _ header: String,
        _ rows: [Row],
        marker: String,
        showCounterexample: Bool = false,
        showDetail: Bool = false,
        showPartialNote: Bool = false
    ) -> [String] {
        guard !rows.isEmpty else { return [] }
        var lines = [header]
        for row in rows.sorted(by: { $0.sortKey < $1.sortKey }) {
            var line = "  \(marker) \(row.label)"
            if showCounterexample {
                let example = row.counterexample.map { "counterexample: \(VerifyResultRenderer.displayValue($0))" }
                line += [example, whyNotExpectedToHold(row)].compactMap(\.self).map { "   [\($0)]" }.joined()
            } else if showDetail, let detail = row.detail {
                line += "   (\(detail))"
            } else if showPartialNote, let note = row.partialNote {
                line += "   (\(note))"
            }
            lines.append(line)
        }
        lines.append("")
        return lines
    }
}
