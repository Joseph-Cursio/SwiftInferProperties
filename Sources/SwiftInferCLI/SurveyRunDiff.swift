import Foundation

/// Row-level comparison of two `RetainedSurveyRun`s.
///
/// ## The design decision that matters: a bucket diff is not enough
///
/// §11.3's best result was two `BodySignalVisitor` rows that moved from
/// `unsupported-carrier: BodySignalVisitor` to `subject not visible to tests`. **Both are
/// Unverifiable.** The bucket count went 61 → 61 and a count-level diff would have reported
/// nothing at all, while what actually happened is that the tool stopped sending a reader to
/// write a `gen()` for a visitor whose subject is `private` anyway.
///
/// So a change of *cause* within one bucket is reported as loudly as a change of bucket. That
/// is the same lesson §9.9 drew from the other side — "a decline-reason count is a hypothesis,
/// not a finding, until the rows are opened" — with the rows opened mechanically instead of by
/// hand for the fifth time.
///
/// ## The second decision: the subject fingerprint splits the verdict changes
///
/// `SuggestionIdentity` deliberately omits the body (§10.2 — it also keys `decisions.json` and
/// the user's `// swiftinfer: skip` markers, which must survive a refactor), so a row keeps
/// its identity across an edit. That is exactly right for diffing *the same law about the same
/// subject*, and it means a verdict change has two very different readings:
///
///   - **the body changed too** — expected; the code moved and the verdict followed it.
///   - **the body is byte-identical** — the *tool* changed, or the run is not deterministic.
///     This is the alarming one, and it is the reading a count can never surface.
///
/// `SurveyRecord.subjectFingerprint` already carries what separates them. A `nil` on either
/// side means "cannot tell" and is reported as its own answer rather than folded into either
/// — the same posture `VerifyEvidence`'s missing-fingerprint gate takes.
///
/// **A third reading since #701: the body is identical and the law's data outside it moved.** A
/// `documented-range` law's bounds live in the doc comment, so editing only them changes the law
/// and leaves the body alone. `subjectFingerprint` stays bodies-only for exactly this reason, and
/// the folded value rides beside it (`SurveyRecord.lawDataFingerprint`); when both sides carry one
/// and they differ over an identical body, the row says so instead of `body IDENTICAL`. When only
/// one side carries it — a run from before the field, against one after — the bodies decide, and
/// a verdict move over identical bodies is the tool's, as it should read.
enum SurveyRunDiff {

    /// Which of the reader-facing buckets a record lands in.
    ///
    /// Mirrors `ProveThenShowRenderer`'s classification so a diff speaks the vocabulary the
    /// reader saw, with one deliberate exception: Expected-to-hold and Disproven are **not**
    /// split here. That split is computed from tier plus coverage plus attribution at render
    /// time, and re-deriving it would be a second copy of a rule that has already moved once.
    /// A refutation is a refutation for diffing purposes; the retained run keeps the tier map
    /// so a reader can take the split from the report it came with.
    enum Bucket: String, Sendable {
        case proven = "Proven"
        case refuted = "Refuted"
        case unverifiable = "Unverifiable"
        case inconclusive = "Inconclusive"

        static func of(_ outcome: SwiftInferCommand.Verify.SurveyOutcome) -> Self {
            switch outcome {
            case .measuredBothPass: return .proven
            case .measuredDefaultFails: return .refuted
            case .architecturalCoveragePending: return .unverifiable
            case .measuredEdgeCaseAdvisory, .measuredError: return .inconclusive
            }
        }
    }

    /// What the fingerprint says about a row whose verdict moved.
    enum SubjectMovement: String, Sendable {
        /// The body changed too — the ordinary reading.
        case bodyChanged = "body changed"
        /// The body is byte-identical, so the change is in the tool or in the run. Read this.
        case bodyIdentical = "body IDENTICAL — the tool changed, not the code"
        /// The body is byte-identical but the law's data outside it differs — a `documented-range`
        /// row whose doc-comment bounds, as PARSED, are not the same on both sides.
        ///
        /// That has two causes the fingerprints cannot separate: the doc comment was edited, or
        /// the tool now reads the same doc comment differently (`lawDataFingerprint` folds the
        /// bounds the parser extracted, not the comment's bytes). So the label names both and
        /// claims neither; check the subject's history or the tool's to say which. It stays
        /// distinct from `bodyIdentical` because the law itself moved, whichever side moved it.
        case lawDataChanged = "body identical, law data differs — bounds edited or read differently, cannot tell which"
        /// One side or both carried no fingerprint. Not evidence either way.
        case unknown = "body unknown (no fingerprint on one side)"

        /// `before` / `after` are BODY fingerprints (`SurveyRecord.subjectFingerprint`); the
        /// law-data values are `SurveyRecord.lawDataFingerprint`, compared only when both exist.
        static func of(
            before: String?,
            after: String?,
            beforeLawData: String? = nil,
            afterLawData: String? = nil
        ) -> Self {
            guard let before, let after else { return .unknown }
            guard before == after else { return .bodyChanged }
            if let beforeLawData, let afterLawData, beforeLawData != afterLawData {
                return .lawDataChanged
            }
            return .bodyIdentical
        }
    }

    struct ChangedRow: Sendable, Equatable {
        let identityHash: String
        let subject: String
        let template: String
        let target: String?
        let beforeBucket: Bucket
        let afterBucket: Bucket
        let beforeDetail: String?
        let afterDetail: String?
        let movement: SubjectMovement

        /// `true` when the bucket held and only the decline cause moved — the §11.3 case a
        /// count-level comparison cannot see.
        var isCauseOnly: Bool { beforeBucket == afterBucket }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.identityHash == rhs.identityHash && lhs.target == rhs.target
                && lhs.beforeBucket == rhs.beforeBucket && lhs.afterBucket == rhs.afterBucket
                && lhs.beforeDetail == rhs.beforeDetail && lhs.afterDetail == rhs.afterDetail
        }
    }

    struct Result: Sendable {
        let changed: [ChangedRow]
        let added: [SwiftInferCommand.Verify.SurveyRecord]
        let removed: [SwiftInferCommand.Verify.SurveyRecord]
        let beforeCounts: [Bucket: Int]
        let afterCounts: [Bucket: Int]
        /// Set when the two runs name different targets — a comparison the caller almost
        /// certainly did not mean, surfaced rather than silently performed.
        let targetMismatch: (before: String, after: String)?

        var isEmpty: Bool { changed.isEmpty && added.isEmpty && removed.isEmpty }
    }

    /// Compare two runs, row by row: a law and the target that states it (#747).
    ///
    /// See `paired` for a law whose target one run doesn't have.
    static func compare(before: RetainedSurveyRun, after: RetainedSurveyRun) -> Result {
        let rows = paired(before.records, after.records)

        var changed: [ChangedRow] = []
        for (beforeRecord, afterRecord) in rows.matched {
            let beforeBucket = Bucket.of(beforeRecord.outcome)
            let afterBucket = Bucket.of(afterRecord.outcome)
            // Cause-only moves are IN, deliberately — see the type doc. Compared through
            // `normalisedDetail`, since a build diagnostic embeds the workdir's absolute path
            // and two arms run from different directories otherwise differ on every such row.
            guard beforeBucket != afterBucket
                || detailsDiffer(beforeRecord.outcomeDetail, afterRecord.outcomeDetail)
            else { continue }
            changed.append(
                ChangedRow(
                    identityHash: afterRecord.identityHash,
                    subject: afterRecord.primaryFunctionName,
                    template: afterRecord.templateName,
                    target: afterRecord.target ?? beforeRecord.target,
                    beforeBucket: beforeBucket,
                    afterBucket: afterBucket,
                    beforeDetail: beforeRecord.outcomeDetail,
                    afterDetail: afterRecord.outcomeDetail,
                    movement: SubjectMovement.of(
                        before: beforeRecord.subjectFingerprint,
                        after: afterRecord.subjectFingerprint,
                        beforeLawData: beforeRecord.lawDataFingerprint,
                        afterLawData: afterRecord.lawDataFingerprint
                    )
                )
            )
        }

        return Result(
            changed: changed.sorted(by: bySubjectThenTemplate),
            added: rows.added.sorted(by: byNameThenTarget),
            removed: rows.removed.sorted(by: byNameThenTarget),
            beforeCounts: counts(before.records),
            afterCounts: counts(after.records),
            targetMismatch: before.target == after.target
                ? nil : (before: before.target, after: after.target)
        )
    }

    /// Whether two decline causes differ in substance, ignoring where the run happened.
    ///
    /// **Path collapsing alone was NOT enough, and finding that out took running it.** The
    /// detail is truncated to a fixed length at write time, so a longer corpus directory
    /// (`grdb-corpus` vs `grdb-gen`, 11 characters against 8) pushes the cut three characters
    /// earlier and leaves genuinely different tails — `'SQLExpression' …` against
    /// `'SQLExpression' to …`. Normalising the path cannot undo a truncation that already
    /// happened. The first fix reported all 34 rows unchanged-in-count and was measured on the
    /// same A/B that motivated it, which is the only reason it did not ship.
    ///
    /// So when either side was truncated, only the **common prefix** is compared. That is
    /// principled rather than convenient: a truncated string carries no information past its
    /// cut, so a difference beyond it is not observable from either record and no comparison
    /// can honestly claim to see one.
    static func detailsDiffer(_ before: String?, _ after: String?) -> Bool {
        guard let beforeText = normalisedDetail(before),
              let afterText = normalisedDetail(after) else {
            return normalisedDetail(before) != normalisedDetail(after)
        }
        guard beforeText.hasSuffix(truncationMarker) || afterText.hasSuffix(truncationMarker)
        else { return beforeText != afterText }
        // Drop the marker itself before comparing. Keeping it compares an ellipsis against
        // whatever the longer side had at that offset and reports a difference on every
        // truncated row — the bug this method exists to fix, one layer in. Both records here
        // are clipped to the SAME budget, so the longer normalised string is simply the one
        // whose path ate less of it.
        let beforeBody = droppingUnreliableTail(beforeText)
        let afterBody = droppingUnreliableTail(afterText)
        let shared = min(beforeBody.count, afterBody.count)
        return beforeBody.prefix(shared) != afterBody.prefix(shared)
    }

    /// Strip the marker and the partial token before it.
    ///
    /// A clipped string's **final token is unreliable** — the cut lands wherever the budget
    /// ran out, mid-word as easily as at a boundary. Dropping the marker alone left a residual
    /// class visible on real data: a detail holding several diagnostics joined by `|`, cut
    /// mid-path, compares `| /privat` against `| /private/t`, which no path normalisation can
    /// reach because neither fragment is a complete path.
    ///
    /// Dropping back to the last whitespace boundary is the general form of the same
    /// principle the prefix comparison rests on: do not compare characters whose presence is
    /// an artifact of where the string was cut.
    private static func droppingUnreliableTail(_ text: String) -> String {
        guard text.hasSuffix(truncationMarker) else { return text }
        let body = text.dropLast()
        guard let lastSpace = body.lastIndex(of: " ") else { return String(body) }
        return String(body[body.startIndex ..< lastSpace])
    }

    /// The ellipsis the survey appends when it clips a diagnostic.
    static let truncationMarker = "…"

    /// A decline cause with absolute directory prefixes collapsed, for COMPARISON only.
    ///
    /// **Measured defect, 2026-08-14.** A `build-failed` detail carries the compiler
    /// diagnostic verbatim, which names the verifier workdir —
    /// `/…/<corpus>/.swiftinfer/verify-workdir/shared-survey/Sources/V<hash>/main.swift:94:18`.
    /// Two arms run from different directories therefore differ on **every** build-failed row.
    /// The GRDB generator experiment reported 34 changed rows of which roughly 24 were this
    /// and nothing else: the tool built to surface cause-only changes was manufacturing them.
    ///
    /// Only the **directory prefix** is collapsed. The file name, line and column stay, and so
    /// does every word of the diagnostic — a real change of message, or of the line it points
    /// at, still reports. The normalisation is deliberately not applied to what is DISPLAYED:
    /// the report prints the raw detail, because a reader chasing a build failure needs the
    /// actual path. Compare normalised, show verbatim.
    ///
    /// Conservative in the direction that matters: over-normalising would HIDE a real cause
    /// change, so this collapses path prefixes and nothing else — not whitespace, not hashes,
    /// not the identity-derived target name.
    ///
    /// The one addition: the input a boundary pass crashed or was stopped on is dropped. It is a printed value,
    /// and a `Set` prints in a different order in every process.
    static func normalisedDetail(_ detail: String?) -> String? {
        guard var detail else { return nil }
        if let input = detail.range(of: VerifyEvidenceRecorder.edgeInputLabel) {
            detail = String(detail[..<input.lowerBound])
        }
        // `/a/b/c/main.swift` → `<path>/main.swift`. Anchored on a leading slash so relative
        // mentions and prose containing slashes are untouched.
        let pattern = #"/(?:[A-Za-z0-9_.+@\-]+/)+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return detail }
        let range = NSRange(detail.startIndex..., in: detail)
        return regex.stringByReplacingMatches(
            in: detail, range: range, withTemplate: "<path>/"
        )
    }

    private static func byNameThenTarget(
        _ lhs: SwiftInferCommand.Verify.SurveyRecord, _ rhs: SwiftInferCommand.Verify.SurveyRecord
    ) -> Bool {
        (lhs.primaryFunctionName, lhs.target ?? "") < (rhs.primaryFunctionName, rhs.target ?? "")
    }

    private struct PairedRows {
        var matched: [(SwiftInferCommand.Verify.SurveyRecord, SwiftInferCommand.Verify.SurveyRecord)] = []
        var added: [SwiftInferCommand.Verify.SurveyRecord] = []
        var removed: [SwiftInferCommand.Verify.SurveyRecord] = []
    }

    /// Which rows of two runs are the same one. A law is matched by its target where both runs have
    /// that one. Of what is left, the last row of each run is one pair if there is only that one in
    /// each, as when the target was renamed, or if a row names no target, as in a run from before
    /// records did. The last is the one the evidence keeps.
    private static func paired(
        _ before: [SwiftInferCommand.Verify.SurveyRecord],
        _ after: [SwiftInferCommand.Verify.SurveyRecord]
    ) -> PairedRows {
        let old = Dictionary(grouping: before, by: \.identityHash)
        let new = Dictionary(grouping: after, by: \.identityHash)
        var rows = PairedRows()
        for identity in Set(old.keys).union(new.keys) {
            var olds = lastPerTarget(old[identity] ?? [])
            var news = lastPerTarget(new[identity] ?? [])
            for record in news {
                guard let index = olds.firstIndex(where: { $0.target == record.target }) else { continue }
                rows.matched.append((olds.remove(at: index), record))
                news.removeAll { $0.target == record.target }
            }
            let isUnnamed = (olds + news).contains { $0.target == nil }
            if olds.count == 1 && news.count == 1 || isUnnamed, let last = olds.last, let latest = news.last {
                rows.matched.append((last, latest))
                olds.removeLast()
                news.removeLast()
            }
            rows.removed += olds
            rows.added += news
        }
        return rows
    }

    private static func lastPerTarget(
        _ records: [SwiftInferCommand.Verify.SurveyRecord]
    ) -> [SwiftInferCommand.Verify.SurveyRecord] {
        let last = Dictionary(records.enumerated().map { ($0.element.target, $0.offset) }) { _, later in later }
        return last.values.sorted().map { records[$0] }
    }

    private static func counts(
        _ records: [SwiftInferCommand.Verify.SurveyRecord]
    ) -> [Bucket: Int] {
        var tally: [Bucket: Int] = [:]
        for record in records { tally[Bucket.of(record.outcome), default: 0] += 1 }
        return tally
    }
}
