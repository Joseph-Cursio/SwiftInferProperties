import Foundation
import PropertyLawCore
import SwiftInferCore

/// V1.141 — projection helpers for `SwiftInferCommand.Index`, split out of
/// `SwiftInferCommand.Index.swift` to keep that file + the `Index` struct body within
/// SwiftLint's length caps (the same extension-file pattern the discover
/// commands use). Maps discovered suggestions onto their persisted index
/// rows — algebraic (`Suggestion` → `SemanticIndexEntry`) and interaction
/// (`InteractionInvariantSuggestion` → `InteractionIndexEntry`) — joining
/// any recorded triage decision.
extension SwiftInferCommand.Index {

    // MARK: - Interaction surface (V1.141)

    /// Discover + project the interaction surface for the single-target
    /// `index --target` path. Returns `nil` when
    /// `targetName`/`workingDirectory` are absent (verify's reindex) or
    /// when interaction discovery throws — a failure here must not sink
    /// the algebraic index, so it is caught and surfaced as a warning.
    /// `nil` and not `[]`: `--fresh` must not take a scan that wasn't made for one that found nothing.
    static func interactionEntries(
        for inputs: IndexInputs,
        now: String,
        targets: RowTargets,
        diagnostics: any DiagnosticOutput
    ) -> [InteractionIndexEntry]? {
        guard let targetName = inputs.targetName,
              let workingDirectory = inputs.workingDirectory,
              // The only place this discovery looks. For a target elsewhere it finds nothing and doesn't say so.
              TargetDirectory.isDirectory(workingDirectory.appendingPathComponent("Sources/\(targetName)")) else {
            return nil
        }
        do {
            let suggestions = try SwiftInferCommand.DiscoverInteraction.collectSuggestions(
                target: targetName,
                workingDirectory: workingDirectory
            )
            let decisionsLoad = InteractionDecisionsLoader.load(
                startingFrom: inputs.scanDirectory
            )
            replayWarnings(decisionsLoad.warnings, to: diagnostics)
            let decisionsByHash = interactionDecisionsByHash(from: decisionsLoad.decisions)
            return suggestions.map {
                buildInteractionEntry(from: $0, decisionsByHash: decisionsByHash, now: now, targets: targets)
            }
        } catch {
            diagnostics.writeDiagnostic(
                "warning: interaction-surface indexing skipped for target "
                    + "\(targetName): \(error.localizedDescription)"
            )
            return nil
        }
    }

    private static func interactionDecisionsByHash(
        from decisions: InteractionDecisions
    ) -> [String: InteractionDecisionRecord] {
        Dictionary(
            uniqueKeysWithValues: decisions.records.map { ($0.identityHash, $0) }
        )
    }

    /// Project an `InteractionInvariantSuggestion` (+ any recorded triage
    /// decision) onto an `InteractionIndexEntry`. Mirrors `buildEntry` for
    /// the algebraic surface: store the `0x` display hash, join the
    /// decision on the normalized (no-`0x`) hash, and stamp
    /// `firstSeenAt`/`lastSeenAt` with `now` (upsert preserves the prior
    /// `firstSeenAt` for already-known invariants).
    static func buildInteractionEntry(
        from suggestion: InteractionInvariantSuggestion,
        decisionsByHash: [String: InteractionDecisionRecord],
        now: String,
        targets: RowTargets? = nil
    ) -> InteractionIndexEntry {
        let decisionRecord = decisionsByHash[suggestion.identity.normalized]
        return InteractionIndexEntry(
            identityHash: suggestion.identity.display,
            family: suggestion.family.rawValue,
            reducerQualifiedName: suggestion.reducerQualifiedName,
            stateTypeName: suggestion.stateTypeName,
            actionTypeName: suggestion.actionTypeName,
            predicate: suggestion.predicate,
            location: suggestion.reducerLocation,
            score: suggestion.score,
            tier: suggestion.tier.label,
            firstSeenAt: now,
            lastSeenAt: now,
            moduleName: suggestion.moduleName ?? targets?.target(of: suggestion.reducerLocation),
            decision: decisionRecord?.decision.rawValue,
            decisionAt: decisionRecord.map { isoTimestamp(from: $0.timestamp) }
        )
    }

    // MARK: - Algebraic surface (Suggestion → SemanticIndexEntry)

    /// Module-internal for V1.33.C unit tests. V1.47.C adds the optional
    /// `typeShapesByName` parameter — when present, the projection looks up
    /// the carrier's `TypeShape` and mirrors it onto the entry as
    /// `IndexedTypeShape`. Tests that don't care can pass an empty map.
    static func buildEntry(
        from suggestion: Suggestion,
        decisionsByHash: [String: DecisionRecord],
        now: String,
        typeShapesByName: [String: PropertyLawCore.TypeShape] = [:],
        fingerprintsByLocation: [String: String] = [:]
    ) -> SemanticIndexEntry {
        let evidence = suggestion.evidence.first
        let primaryName = evidence?.displayName ?? "(unknown)"
        let location = evidence.map { "\($0.location)" } ?? "(unknown)"
        // SuggestionIdentity.display = "0x<16-char hex>".
        // DecisionRecord.identityHash = "<16-char hex>" (no 0x prefix).
        // Join on the normalized form.
        let displayHash = suggestion.identity.display
        let normalizedHash = suggestion.identity.normalized
        let decisionRecord = decisionsByHash[normalizedHash]
        let decisionString = decisionRecord?.decision.rawValue
        let decisionAt = decisionRecord.map { isoTimestamp(from: $0.timestamp) }
        let carrier = attributedCarrier(for: suggestion, typeShapesByName: typeShapesByName)
        let typeShape = carrier.typeShape
        let secondary = secondaryHalf(for: suggestion)
        // Hoisted out of the initializer call below rather than inlined: that literal already
        // has ~20 arguments, and SourceKit reports it as unable to type-check in reasonable
        // time once another call joins it. This repo has already shipped a type-check
        // timeout that compiled locally and failed only on CI (`bbd634c`).
        // BODIES ONLY, deliberately: `SurveyRunDiff` reads this column (through the survey
        // record) as a body fingerprint. A `documented-range` row's bounds are folded in where
        // evidence is stamped instead (`SemanticIndexEntry.evidenceFingerprint`), by the same
        // rule discover checks with (#701, `SubjectFingerprint+LawData.swift`).
        let subjectFingerprint = SubjectFingerprint.forSuggestion(
            evidenceLocations: suggestion.evidence.map(\.location),
            byLocation: fingerprintsByLocation
        )
        let structuralBlocker = StructuralBlocker.reason(among: suggestion.score.signals)
            ?? StructuralBlocker.caselessEnumCarrier(typeShape)
        return SemanticIndexEntry(
            identityHash: displayHash,
            templateName: suggestion.templateName,
            score: suggestion.score.total,
            tier: suggestion.score.tierLabel,
            primaryFunctionName: primaryName,
            location: location,
            firstSeenAt: now,
            lastSeenAt: now,
            typeName: carrierType(for: suggestion),
            decision: decisionString,
            decisionAt: decisionAt,
            typeShape: typeShape,
            secondaryFunctionName: secondary.name,
            secondaryMemberShape: secondary.shape,
            secondaryOwner: secondary.owner,
            // #701 — the bounds the doc comment states, which only `DocumentedRangeTemplate`
            // computes; every other template's match carries none, so this is `nil` there.
            documentedRange: suggestion.match?.documentedRangeMatch,
            dedupeBody: suggestion.match?.dedupeCountMatch,
            carrierTypeName: carrier.carrierTypeName,
            isInstanceMethod: evidence?.isInstanceMethod ?? false,
            isMutatingMethod: evidence?.isMutatingMethod ?? false,
            isNullary: evidence?.isNullary ?? false,
            returnsSelfType: evidence?.returnsSelfType ?? false,
            isComputedProperty: evidence?.isComputedProperty ?? false,
            parameterTypeNames: evidence?.parameterTypeNames ?? [],
            qualifiedTypeName: evidence?.qualifiedTypeName,
            structuralBlocker: structuralBlocker,
            // Every function the law names, not just the primary — a round trip is stale if
            // either half was edited. `nil` when any subject's body could not be read, which
            // reads downstream as "cannot validate".
            subjectFingerprint: subjectFingerprint
        )
    }

    /// The entry's generator carrier and its shape: the suggestion's own, except for a `(T) -> T`
    /// round trip over a namespace, which quantifies over `T` and not over the namespace (a type
    /// with no values). Re-attributing that one shape is what stops `caselessEnumCarrier`'s
    /// decline from firing where the carrier is unambiguous — see
    /// `StructuralBlocker.endomorphicNamespaceRoundTripDomain`, which keeps every other shape on
    /// the namespace and so keeps it declining.
    ///
    /// **Only a new projection sees this.** An `index.json` written before it keeps the old
    /// `structuralBlocker` until `swift-infer index` runs again: verify's implicit reindex
    /// (`VerifyHarness.isStale`) compares source mtimes, not the tool that wrote the index, so a
    /// survey over an untouched package still files the pair as `not-a-candidate`.
    private static func attributedCarrier(
        for suggestion: Suggestion,
        typeShapesByName: [String: PropertyLawCore.TypeShape]
    ) -> (carrierTypeName: String?, typeShape: IndexedTypeShape?) {
        let ownerShape = indexedTypeShape(for: suggestion, typeShapesByName: typeShapesByName)
        let namespaceDomain = StructuralBlocker.endomorphicNamespaceRoundTripDomain(
            templateName: suggestion.templateName,
            ownerShape: ownerShape,
            evidence: suggestion.evidence
        ) { indexedTypeShape(named: $0, in: typeShapesByName) }
        guard let namespaceDomain else { return (suggestion.carrierTypeName, ownerShape) }
        return (namespaceDomain, indexedTypeShape(named: namespaceDomain, in: typeShapesByName))
    }

    /// V1.49.C.2 — read the second-half function name from the Suggestion's
    /// evidence array, for the templates whose law names TWO functions. The
    /// round-trip template emits `evidence = [forward, reverse]`; v1.49
    /// persists the second half so that verify calls the function that the
    /// suggestion names. Returns `nil` for single-function templates and
    /// for evidence arrays with fewer than 2 entries.
    ///
    /// **`differential-equivalence` joined 2026-08-08**, and it needed no new
    /// machinery — `DifferentialTemplate.makeConstraint` already emits
    /// `evidence: { [$0.reference.inferenceEvidence, $0.variant.inferenceEvidence] }`,
    /// the same two-element shape in the same order. Only this guard stood
    /// between it and the index, so its verify path declined
    /// `unsupported-template` while the pair it needed was being computed and
    /// thrown away one function earlier.
    ///
    /// This is deliberately the *non-curated* route. `dual-style-consistency`
    /// recovers its pair from a hand-maintained table because its index entry
    /// records only one name; a differential pair reconstructs from the entry
    /// itself, so there is no list to keep in step with the corpus. Prefer this
    /// shape for any future two-function template — the curated table is the
    /// fallback for templates that cannot do this, not the pattern to copy.
    ///
    /// The set is named rather than open (`evidence.count >= 2` alone) because
    /// several single-function templates emit a second evidence entry for the
    /// carrier or a corroborating test, and persisting that as a *function*
    /// name would hand the verify resolver a call expression that does not
    /// exist.
    ///
    /// **`emptiness-agreement` joined for #701**, on the same evidence shape:
    /// `[predicate, measure]` (`EmptinessAgreementTemplate.makeConstraint`). Its verify
    /// resolver needs the measure's name to state the law at all.
    private static let twoFunctionTemplates: Set<String> = [
        "round-trip",
        "differential-equivalence",
        TemplateName.emptinessAgreement.rawValue,
    ]

    private static func secondaryFunctionName(for suggestion: Suggestion) -> String? {
        guard twoFunctionTemplates.contains(suggestion.templateName) else { return nil }
        guard suggestion.evidence.count >= 2 else { return nil }
        return suggestion.evidence[1].displayName
    }

    /// The second-half columns at once, so `buildEntry` spends one line on them —
    /// it sits at SwiftLint's 50-line body cap.
    private static func secondaryHalf(
        for suggestion: Suggestion
    ) -> SecondaryHalf {
        SecondaryHalf(
            name: secondaryFunctionName(for: suggestion),
            shape: secondaryMemberShape(for: suggestion),
            owner: secondaryFunctionName(for: suggestion).flatMap { _ in .ofSecondFunction(in: suggestion) }
        )
    }

    private struct SecondaryHalf {
        let name: String?
        let shape: MemberAccessShape?
        let owner: FunctionOwner?
    }

    /// #701 — whether the second evidence row is a computed property, for the one template
    /// whose verify law READS the second half off a value (`value.count` vs `value.count()`).
    ///
    /// Only `emptiness-agreement`, and deliberately not every two-function template: the
    /// round-trip and differential halves are applied as functions, so the flag would be a
    /// column nothing reads, and writing it would change rows that verify spells the same way
    /// either way. `nil` therefore means "this template does not need it" on those rows and
    /// "indexed before the column existed" on an `emptiness-agreement` row.
    private static func secondaryMemberShape(for suggestion: Suggestion) -> MemberAccessShape? {
        guard suggestion.templateName == TemplateName.emptinessAgreement.rawValue,
              suggestion.evidence.count >= 2 else { return nil }
        return MemberAccessShape(isComputedProperty: suggestion.evidence[1].isComputedProperty)
    }

    /// V1.47.C — look up the carrier's TypeShape by bare name (no generic
    /// argument list) and mirror it onto the entry. Returns `nil` when the
    /// carrier is a free function (no carrier), a stdlib raw type the
    /// indexer doesn't store TypeShapes for, or a third-party type whose
    /// primary declaration isn't in the indexed source.
    private static func indexedTypeShape(
        for suggestion: Suggestion,
        typeShapesByName: [String: PropertyLawCore.TypeShape]
    ) -> IndexedTypeShape? {
        // V1.149 — prefer the generator carrier (the param type the
        // `Gen<T>` must produce) over the owner when they diverge, so a
        // non-raw `T` on an unrelated owner resolves its own shape.
        guard let carrier = suggestion.carrierTypeName ?? suggestion.carrier else { return nil }
        return indexedTypeShape(named: carrier, in: typeShapesByName)
    }

    /// The scanned shape of `typeName` (generic arguments stripped), or `nil` for a type the
    /// scan did not declare — `String`, or anything from another package.
    private static func indexedTypeShape(
        named typeName: String,
        in typeShapesByName: [String: PropertyLawCore.TypeShape]
    ) -> IndexedTypeShape? {
        typeShapesByName[bareTypeName(from: typeName)].map(IndexedTypeShape.init(from:))
    }

    /// Strip the generic argument list from a carrier name so the
    /// `TypeShape` lookup hits the bare declaration name. e.g.
    /// `"OrderedSet<Element>"` → `"OrderedSet"`, `"Complex<Double>"` →
    /// `"Complex"`, `"Int"` → `"Int"`.
    ///
    /// @lint.effect idempotent
    static func bareTypeName(from carrier: String) -> String {
        if let openAngle = carrier.firstIndex(of: "<") {
            return String(carrier[..<openAngle])
        }
        return carrier
    }

    /// V1.34.C — carrier-type extraction. `nil` flows through to the
    /// emitted `SemanticIndexEntry.typeName`, which renders as `(none)` in
    /// `query` output and matches `query --type none`.
    private static func carrierType(for suggestion: Suggestion) -> String? {
        suggestion.carrier
    }
}
