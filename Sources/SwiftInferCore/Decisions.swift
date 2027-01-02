import Foundation

// Deliberately parallel to v2's `InteractionDecision` (same four verdicts) but a *distinct*
// persistence vocabulary: this v1 enum uses the synthesized `acceptedAsConformance` rawValue,
// whereas `InteractionDecision` pins `"accepted-as-conformance"`. The two JSON schemas
// (`decisions.json` vs `interaction-decisions.json`) must diverge on the wire, so these can't
// share a raw-valued type — see the schema-version note above.
// swiftprojectlint:disable:next parallel-enum-shape
/// User decision recorded against a discovered suggestion. PRD §3.6
/// step 8 + §8 + §17.1. Four states per the M6 plan's open decision #2
/// (`skipped` ≠ `rejected`) extended in the M7 plan's open decision #1:
///
/// - `accepted` — user chose Option A in `--interactive` triage; M6.4
///   wrote the lifted property test stub to `Tests/Generated/SwiftInfer/`.
/// - `acceptedAsConformance` — user chose Option B (M7.5 RefactorBridge);
///   the conformance extension was written to
///   `Tests/Generated/SwiftInferRefactors/<TypeName>/<ProtocolName>.swift`.
///   Distinct from `accepted` so `swift-infer metrics` (v1.1+, PRD §17.1)
///   can split per-arm adoption rates and `drift` can distinguish "user
///   took Option A" from "user took Option B" from "user took both."
///   Drift treats this case as suppression-equivalent to `.accepted`.
/// - `rejected` — user chose `n` in triage; suggestion is hidden from
///   future runs and from drift warnings.
/// - `skipped` — user chose `s`; "decide later" — the suggestion will
///   re-surface in future `discover` runs but `drift` doesn't warn on
///   it (the user has acknowledged it).
///
/// **Schema-version note.** The existing rawValues (`accepted`,
/// `rejected`, `skipped`) stay stable across the v1 → v2 schema bump
/// so v1 records load cleanly on v2 readers. The new
/// `acceptedAsConformance` rawValue is additive: v2 records using it
/// will fail to decode on v1 readers (the synthesized rawValue switch
/// throws on unknown). The `Decisions.schemaVersion` field exists
/// exactly for this — v2 writers stamp `2`, v1 readers see the higher
/// number and warn.
public enum Decision: String, Sendable, Equatable, Codable, CaseIterable {
    case accepted
    case acceptedAsConformance
    case rejected
    case skipped

    /// Whether it answers the question for good. A skip only means "not now".
    public var isSettled: Bool { self != .skipped }
}

/// Per-signal weight snapshot recorded at decision time. PRD §17.1
/// "Signal weights that contributed" — used by §17.2's calibration
/// loop to track which weights are predictive of acceptance.
///
/// Stored as `kind`/`weight` pairs (not the full `Signal` value) so
/// the JSON file stays compact: detail strings are descriptive text
/// that bloats persistence without contributing to calibration.
public struct SignalSnapshot: Sendable, Equatable, Codable {
    public let kind: String
    public let weight: Int

    public init(kind: String, weight: Int) {
        self.kind = kind
        self.weight = weight
    }
}

/// One entry in `.swiftinfer/decisions.json`. PRD §17.1 specifies the
/// per-decision fields the calibration loop consumes.
public struct DecisionRecord: Sendable, Equatable, Codable {

    /// Stable suggestion-identity hash per PRD §7.5 — matches
    /// `SuggestionIdentity.normalized` (16-char uppercase hex,
    /// no `0x` prefix).
    public let identityHash: String

    /// Template that produced the suggestion (`"idempotence"`,
    /// `"round-trip"`, etc.).
    public let template: String

    /// Score the suggestion had at decision time. Stored alongside the
    /// signal snapshot so calibration can detect score-threshold drift
    /// across kit versions.
    public let scoreAtDecision: Int

    /// Tier the suggestion fell into at decision time. V1.68 — the
    /// *effective* tier: `Score.tier` promoted through
    /// `Tier.promoted(byVerifyOutcome:)`, so a `.strong` pick with
    /// `.measuredBothPass` verify evidence records as `.verified`
    /// (matching what `discover` rendered). Falls back to the base
    /// score-derived tier when no verify evidence was loaded.
    public let tier: Tier

    /// User's choice.
    public let decision: Decision

    /// Wall-clock time of the decision. ISO8601-encoded in JSON for
    /// human readability + cross-platform parsing.
    public let timestamp: Date

    /// Per-signal weight snapshot — see `SignalSnapshot` doc. Empty
    /// when the calibration metadata isn't tracked (e.g. for skip
    /// markers honored from M1.5's `// swiftinfer: skip` machinery
    /// which predates this schema).
    public let signalWeights: [SignalSnapshot]

    /// #711 — the dedupe route the accepted row carried (`TemplateMatch.dedupeCount`), so
    /// `accept-check` re-checks the count laws the ACCEPTED stub writes, even after an edit the
    /// body gate no longer admits. That edit is the regression the laws exist to catch, and a
    /// re-scan alone would stop checking them on exactly that code. `nil` for every other row, and
    /// on records written before the field; synthesized `Codable` decodes it with `decodeIfPresent`.
    public let dedupeBody: DedupeBody?

    public init(
        identityHash: String,
        template: String,
        scoreAtDecision: Int,
        tier: Tier,
        decision: Decision,
        timestamp: Date,
        signalWeights: [SignalSnapshot] = [],
        dedupeBody: DedupeBody? = nil
    ) {
        self.identityHash = identityHash
        self.template = template
        self.scoreAtDecision = scoreAtDecision
        self.tier = tier
        self.decision = decision
        self.timestamp = timestamp
        self.signalWeights = signalWeights
        self.dedupeBody = dedupeBody
    }
}

/// Top-level `.swiftinfer/decisions.json` shape. Wraps the decision
/// list with a schema version so future changes can be detected and
/// migrated without silent data loss.
///
/// Per the M6 plan's open decision #7, `upserting` is the canonical
/// mutator: a second decision on the same identity replaces the
/// first. The latest decision is what's currently in effect; v1.1+
/// can layer history-stacking on top via a separate opt-in if
/// calibration discovers a need.
public struct Decisions: Sendable, Equatable, Codable {

    /// Bumped when the on-disk schema changes incompatibly. v1 shipped
    /// version `1` (M6.1); v2 shipped version `2` (M7.5) — additive
    /// extension adding the `Decision.acceptedAsConformance` case for
    /// RefactorBridge Option B accepts. v1 records load cleanly on v2
    /// readers; v2 records using the new case fail to decode on v1
    /// readers (the synthesized rawValue switch throws). Loaders that
    /// see a higher number warn and load what they can.
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let records: [DecisionRecord]

    /// Records of the file that this version can't read. They are written back as they are.
    public let unreadRecords: [UnreadRecord]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        records: [DecisionRecord] = [],
        unreadRecords: [UnreadRecord] = []
    ) {
        self.schemaVersion = schemaVersion
        self.records = records
        self.unreadRecords = unreadRecords
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case records
    }

    /// Reads the records one by one, so that one this version doesn't know leaves the others standing.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let found = try UnreadRecord.split(
            container.decode([UnreadRecord.Element<DecisionRecord>].self, forKey: .records)
        )
        try self.init(
            schemaVersion: container.decode(Int.self, forKey: .schemaVersion),
            records: found.records,
            unreadRecords: found.unread
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        var list = container.nestedUnkeyedContainer(forKey: .records)
        for record in records {
            try list.encode(record)
        }
        for record in unreadRecords {
            try list.encode(record)
        }
    }

    /// The empty value — schema version present, no records yet.
    /// `DecisionsLoader.load` returns this when the file doesn't exist.
    public static let empty = Self()

    /// Look up a decision by suggestion-identity hash. Used by the
    /// `--interactive` flow ("has this been triaged?") and `drift`
    /// ("does this new suggestion already have a decision?"). A file can hold two, as after a merge that
    /// kept both sides: the newest counts, and of two of the same time the later one in the file.
    public func record(for identityHash: String) -> DecisionRecord? {
        records.reversed().filter { $0.identityHash == identityHash }.max { $0.timestamp < $1.timestamp }
    }

    /// Whether `suggestion` was accepted or rejected, rather than skipped or never asked about.
    public func isSettled(_ suggestion: Suggestion) -> Bool {
        record(for: suggestion.identity.normalized)?.decision.isSettled == true
    }

    /// Append-or-overwrite by identity (open decision #7). Returns a
    /// new `Decisions` with the prior record for the same identity
    /// removed (if any) and the new record appended at the end. The
    /// trailing-append shape keeps re-saved JSON stable for
    /// freshly-decided suggestions while leaving the previously-stable
    /// records in place.
    public func upserting(_ record: DecisionRecord) -> Self {
        let withoutPrior = records.filter { $0.identityHash != record.identityHash }
        return Self(
            schemaVersion: schemaVersion,
            records: withoutPrior + [record],
            unreadRecords: unreadRecords.filter { $0.identityHash != record.identityHash }
        )
    }

    /// Fold another `Decisions` into this one (V1.4.1). Used by
    /// `swift-infer metrics` to aggregate `.swiftinfer/decisions.json`
    /// across multiple benchmark corpora into one in-memory
    /// `Decisions` for §17.2 reporting. Identity-keyed; on collision
    /// the record with the later `timestamp` wins (mirrors the
    /// `upserting(_:)` "latest decision in effect" posture), and an
    /// EQUAL timestamp is broken by the records' canonical encoding
    /// rather than by which side of `merge` they arrived on — see
    /// `IdentityKeyedFold` for why that distinction is the whole fix.
    public func merge(_ other: Self) -> Self {
        Self(
            schemaVersion: max(schemaVersion, other.schemaVersion),
            records: IdentityKeyedFold.merged(
                primary: records,
                secondary: other.records,
                identity: \.identityHash,
                timestamp: \.timestamp
            ),
            unreadRecords: UnreadRecord.merged(unreadRecords, other.unreadRecords)
        )
    }
}
