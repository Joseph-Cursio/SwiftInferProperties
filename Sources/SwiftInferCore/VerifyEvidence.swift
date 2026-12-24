import Foundation

// Intentionally mirrors the CLI's `SurveyOutcome` (byte-identical raw values), kept as a
// separate Core type per the note above and bridged by `VerifyEvidenceRecorder`. Not drift.
// swiftprojectlint:disable:next parallel-enum-shape
/// Outcome of a `swift-infer verify` run, as persisted to
/// `.swiftinfer/verify-evidence.json`. The five categories match the
/// `--all-from-index` survey's classification (`SurveyOutcome` in
/// `SwiftInferCLI`) — this is the Core-level persisted-evidence
/// vocabulary, kept separate from the CLI survey-output type so Core
/// carries no CLI dependency and the two layers can diverge if needed.
///
/// - `measuredBothPass` — the property held across the default trial
///   budget and the edge-case-biased pass.
/// - `measuredEdgeCaseAdvisory` — held for the finite domain but a
///   curated edge case surfaced a counterexample.
/// - `measuredDefaultFails` — the default pass found a counterexample;
///   the property is verify-disproven.
/// - `measuredError` — the verify run reached execution but errored
///   (parse failure, unexpected exception).
/// - `architecturalCoveragePending` — the pick errored before reaching
///   `swift build` execution (unsupported carrier / pair / template,
///   or a reclassified build failure). Not yet measurable; not a
///   property verdict.
public enum VerifyEvidenceOutcome: String, Sendable, Equatable, Codable, CaseIterable {
    case measuredBothPass = "measured-bothPass"
    case measuredEdgeCaseAdvisory = "measured-edgeCaseAdvisory"
    case measuredDefaultFails = "measured-defaultFails"
    case measuredError = "measured-error"
    case architecturalCoveragePending = "architectural-coverage-pending"
}

/// Top-level `.swiftinfer/verify-evidence.json` shape. Wraps the
/// evidence list with a schema version, mirroring `Decisions`.
///
/// `upserting` is the canonical mutator: a second verify run on the
/// same identity replaces the first — the latest run is the evidence
/// currently in effect (a re-run reflects a code or kit change worth
/// keeping).
public struct VerifyEvidenceLog: Sendable, Equatable, Codable {

    /// Bumped when the on-disk schema changes incompatibly. Ships at
    /// version `1` (v1.64). Loaders that see a higher number warn and
    /// load what they can — same posture as `Decisions`.
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let records: [VerifyEvidence]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        records: [VerifyEvidence] = []
    ) {
        self.schemaVersion = schemaVersion
        self.records = records
    }

    /// The empty value — schema version present, no records yet.
    /// `VerifyEvidenceStore.load` returns this when the file is absent.
    public static let empty = Self()

    /// Look up evidence by suggestion-identity hash. Used by the
    /// `discover` explainability annotation ("does this suggestion have
    /// verify evidence?").
    public func record(for identityHash: String) -> VerifyEvidence? {
        records.first { $0.identityHash == identityHash }
    }

    /// Append-or-overwrite by identity. Returns a new log with the
    /// prior record for the same identity removed (if any) and the new
    /// record appended at the end — the trailing-append shape keeps
    /// re-saved JSON stable for previously-recorded evidence. Mirrors
    /// `Decisions.upserting`.
    public func upserting(_ record: VerifyEvidence) -> Self {
        let withoutPrior = records.filter { $0.identityHash != record.identityHash }
        return Self(
            schemaVersion: schemaVersion,
            records: withoutPrior + [record]
        )
    }

    /// Fold another `VerifyEvidenceLog` into this one (V1.69). Used by
    /// `swift-infer metrics` to aggregate `.swiftinfer/verify-evidence.json`
    /// across multiple `--decisions` corpora into one in-memory log for
    /// the §17.2 cross-reference. Identity-keyed; on collision the
    /// record with the later `capturedAt` wins (mirrors `upserting(_:)`'s
    /// "latest run in effect" posture and `Decisions.merge`), and an
    /// EQUAL `capturedAt` is broken by canonical encoding — see
    /// `IdentityKeyedFold`. The result is sorted by `capturedAt` then
    /// `identityHash`, so the aggregate is order-deterministic in its
    /// rows AND in their contents.
    public func merge(_ other: Self) -> Self {
        Self(
            schemaVersion: max(schemaVersion, other.schemaVersion),
            records: IdentityKeyedFold.merged(
                primary: records,
                secondary: other.records,
                identity: \.identityHash,
                timestamp: \.capturedAt
            )
        )
    }
}

/// One persisted verify outcome, keyed by suggestion identity.
///
/// The machine-evidence counterpart to `DecisionRecord` — deliberately
/// a separate value type in a separate file (`.swiftinfer/
/// verify-evidence.json`) rather than a field on `DecisionRecord`:
///
///   - **Orthogonal lifecycles.** A suggestion can carry verify
///     evidence with no user decision yet (the `verify` gesture is
///     independent of `--interactive` triage), and a user can decide
///     on a suggestion that was never verified. Folding evidence into
///     `DecisionRecord` would force one of `decision` / evidence to be
///     absent-but-present-in-shape.
///   - **No schema migration.** `Decisions` is at schema v2; adding an
///     evidence field would be a v3 bump with the v1→v2→v3 reader
///     compatibility dance. A parallel file with its own
///     `schemaVersion` avoids touching the decisions format at all.
public struct VerifyEvidence: Sendable, Equatable, Codable {

    /// Stable suggestion-identity hash in the canonical persisted form —
    /// `SuggestionIdentity.normalized`: 16-char uppercase hex, no `0x`
    /// prefix, matching `DecisionRecord.identityHash`. The join key
    /// against `decisions.json` and against `discover` suggestions.
    /// Note `SemanticIndexEntry.identityHash` uses the `0x`-prefixed
    /// `display` form — `VerifyEvidenceRecorder.normalizedIdentityHash`
    /// strips it on write.
    public let identityHash: String

    /// Template that produced the suggestion (`"round-trip"`,
    /// `"idempotence"`, etc.). Stored for human readability of the
    /// evidence file and so a consumer can annotate without a separate
    /// index lookup.
    public let template: String

    /// The verify verdict — see `VerifyEvidenceOutcome`.
    public let outcome: VerifyEvidenceOutcome

    /// Short human-readable detail: trial counts for `measuredBothPass`,
    /// the failing trial for `measuredDefaultFails`, the
    /// architectural-pending category for `architecturalCoveragePending`.
    /// `nil` when the outcome carries no extra detail.
    public let detail: String?

    /// Cycle 136 — the number of Action cases the verify run did NOT fully
    /// explore under Phase B's relaxed exploration: the non-constructible
    /// ones, plus those sent in one fixed form only (a `Result` payload is
    /// only ever `.failure`). Outside TCA it counts the cases with a payload,
    /// which are sent only as `allCases` lists them. Evidence recorded before the second kind was
    /// counted can say `0` for such a run. `0` means **full action-space coverage**; `> 0` means a
    /// partial exploration; `nil` means coverage was not recorded (legacy
    /// evidence written before cycle 136 — treated conservatively as *not*
    /// full coverage). This is the gate for the cycle-135 Finding-G
    /// pin-overrule: a measured `bothPass` overrules the cardinality /
    /// biconditional `.possible` pin **only** when `excludedActionCount == 0`
    /// (see `InteractionVerifyEvidenceScoring`). Optional so old
    /// `verify-evidence.json` files decode unchanged (synthesized Codable
    /// uses `decodeIfPresent`/`encodeIfPresent` for optionals — no schema
    /// bump).
    public let excludedActionCount: Int?

    /// Whether the run is known to have tried every action in full. False when some were left out or
    /// sent in one form only, and when the count was never recorded. An algebraic law has no actions,
    /// so it is false there too: ask only about interaction evidence.
    public var triedEveryAction: Bool { excludedActionCount == 0 }

    /// Wall-clock time the verify run completed. ISO8601-encoded in
    /// JSON for human readability + cross-platform parsing.
    public let capturedAt: Date

    /// swift-infer version string that produced this evidence. Consumers
    /// reading evidence stamped by an older binary surface a staleness
    /// warning, mirroring the SemanticIndex staleness pattern.
    public let swiftInferVersion: String

    /// V1.142 — the first failing input the verify run found, as rendered by
    /// the stub (`VERIFY_DEFAULT_INPUT`). `nil` unless `outcome` is
    /// `.measuredDefaultFails`. Persisted so the v1.143 replay corpus and
    /// `discover` annotations can surface the counterexample without re-running.
    public let counterexample: String?

    /// V1.142 — the minimal still-failing input after shrinking
    /// (`VERIFY_DEFAULT_SHRUNK`), or `nil` when the carrier wasn't shrinkable
    /// (no shrink phase) or the outcome isn't a default-fail.
    public let shrunkCounterexample: String?

    /// V1.142 — the verify stub's replayable seed (the deterministic Xoshiro
    /// state derived from the identity hash), serialized as colon-joined hex.
    /// Persisted for the v1.143 replay corpus. `nil` for non-default-fail runs.
    public let seed: String?

    /// V1.142 — package-relative path to the regression test the auto-bridge
    /// wrote from this counterexample, or `nil` when none was emitted
    /// (auto-bridge off, non-auto-derivable template, or non-default-fail).
    public let regressionTestPath: String?

    /// #174 — which corpus checkout this verdict was taken against, when the
    /// survey path-depends on one. `nil` for a library-carrier survey, where no
    /// local checkout is in the graph and the pinned dependencies are the whole
    /// answer.
    ///
    /// **`swiftInferVersion` records half the graph; this records the other
    /// half.** Since #172 a corpus sharing an identity with one of the verifier's
    /// own dependencies supersedes the pin, so a law can be checked against
    /// whatever is checked out next door. #175 warns a human about that at run
    /// time, which is not the same thing: the warning is gone once the terminal
    /// scrolls, and the *stream* is what gets compared later. Two survey streams
    /// taken a week apart are not comparable without this, and nothing in either
    /// would say why — the same failure `fixtures/whole-corpus-survey` exists to
    /// prevent, where a run destroyed the artifact it was being compared against.
    ///
    /// A rendered string rather than a structured triple, deliberately: the
    /// interesting cases are *not* uniform. A corpus need not be a git checkout,
    /// so there is no revision to put in a `revision` field, and a schema that
    /// demands one invites a synthesized value. `CorpusProvenance.describe`
    /// distinguishes the three honest answers and this stores what it said.
    ///
    /// Optional so existing `verify-evidence.json` files decode unchanged —
    /// synthesized `Codable` uses `decodeIfPresent` for optionals, so no schema
    /// bump, the same argument `excludedActionCount` makes above.
    public let corpusProvenance: String?

    /// Fingerprint of the SUBJECT CODE this measurement was taken against
    /// (`SubjectFingerprint`), so a later run can ask *was this measured on the code that is
    /// here now?* — a question `identityHash` cannot answer, because identity is
    /// deliberately stable across body edits (PRD §7.5, §16 #1).
    ///
    /// `nil` for records written before fingerprinting shipped, and for a subject whose body
    /// could not be read. **Absent is treated as unvalidatable, not as valid**: the scoring
    /// pass withholds the outcome rather than trusting it, so the 349 records already on disk
    /// stop promoting until re-verified. That is the deliberate cost of closing road test
    /// §10.2 — see `VerifyEvidenceScoring`.
    public let subjectFingerprint: String?

    /// #711 — the companion laws verify ran inside this entry (`CompanionLawOutcome`): #671's
    /// dedupe count laws on a dedupe's `idempotence` entry. `nil` when the entry has none, and on
    /// every record written before the field existed; synthesized `Codable` decodes it with
    /// `decodeIfPresent`, so no schema bump, the argument `excludedActionCount` makes above.
    /// `outcome` stays the primary law's: a companion failure never becomes `measuredDefaultFails`.
    public let companionLaws: [CompanionLawOutcome]?

    public init(
        identityHash: String,
        template: String,
        outcome: VerifyEvidenceOutcome,
        detail: String?,
        capturedAt: Date,
        swiftInferVersion: String,
        excludedActionCount: Int? = nil,
        counterexample: String? = nil,
        shrunkCounterexample: String? = nil,
        seed: String? = nil,
        regressionTestPath: String? = nil,
        corpusProvenance: String? = nil,
        subjectFingerprint: String? = nil,
        companionLaws: [CompanionLawOutcome]? = nil
    ) {
        self.identityHash = identityHash
        self.template = template
        self.outcome = outcome
        self.detail = detail
        self.capturedAt = capturedAt
        self.swiftInferVersion = swiftInferVersion
        self.excludedActionCount = excludedActionCount
        self.counterexample = counterexample
        self.shrunkCounterexample = shrunkCounterexample
        self.seed = seed
        self.regressionTestPath = regressionTestPath
        self.corpusProvenance = corpusProvenance
        self.subjectFingerprint = subjectFingerprint
        self.companionLaws = companionLaws
    }
}
