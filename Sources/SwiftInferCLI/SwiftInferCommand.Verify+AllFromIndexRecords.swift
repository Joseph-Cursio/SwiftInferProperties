import Foundation
import SwiftInferCore

/// Turning a verify outcome into a `SurveyRecord` — split from
/// `SwiftInferCommand.Verify+AllFromIndex.swift` when it hit SwiftLint's 400-line cap.
///
/// The seam is *driving the survey* versus *classifying what came back*. Every
/// function here answers the same question — given what happened, which of the
/// five outcomes is it, and what should the detail say — and that question is
/// where this survey's reporting defects have lived: an entry declining for a
/// reason it does not have reads as a coverage gap, and the census then points
/// work at the wrong constraint.
extension SwiftInferCommand.Verify {

    /// Build a `SurveyRecord` for an error/architectural-pending outcome from
    /// the entry's context. Extracted so `surveyRecord(for:…)` stays under the
    /// function-body-length cap.
    static func surveyErrorRecord(
        _ context: RecordContext,
        _ outcome: SurveyOutcome,
        _ detail: String?
    ) -> SurveyRecord {
        SurveyRecord(
            identityHash: context.identityHash,
            templateName: context.templateName,
            primaryFunctionName: context.primaryFunctionName,
            carrier: context.carrier,
            outcome: outcome,
            outcomeDetail: detail,
            tier: context.tier,
            subjectFingerprint: context.subjectFingerprint,
            lawDataFingerprint: context.lawDataFingerprint,
            target: context.target
        )
    }

    /// The record of an entry whose composition, build or run threw.
    ///
    /// A timeout is `measured-error`, not architectural-coverage-pending, which reads as "out of
    /// scope, nothing to fix". A run that never ended is a defect in what we generated, and a build
    /// that never ended is a broken machine or network (#749). Conflating the two is how the §9.2
    /// codegen bugs stayed invisible; see `VerifierSubprocess.defaultRunTimeout`.
    ///
    /// `.unsupportedCarrier` / `.unsupportedPair` / `.unsupportedTemplate` do map to
    /// architectural-coverage-pending: the architecture is feature-complete for these errors' fix
    /// paths (cycle-46 framing), so the residual is measurement-tooling gaps.
    static func errorRecord(for error: VerifyError, context: RecordContext) -> SurveyRecord {
        if case let .runnerCrashed(reason) = error, reason.hasPrefix("timed-out:") {
            return surveyErrorRecord(context, .measuredError, reason)
        }
        return surveyErrorRecord(context, .architecturalCoveragePending, detail(for: error))
    }

    /// Decline an entry a DISCOVERY signal already knew not to try (`StructuralBlocker`).
    ///
    /// Trying it would report whichever error the composer reaches first, and that
    /// error names the carrier — which is not the reason. Measured 2026-08-05: all
    /// 45 cross-module round-trip pairs in this repo's index were filed as
    /// `unsupported-carrier`, i.e. as a carrier-reach gap they are not.
    ///
    /// **Saves no build in the general case** — `buildStubBundle` throws before
    /// `runSwiftBuild` for an underivable carrier, so these already declined for
    /// free. What changes is the census. (It did save one: the single cross-type
    /// entry whose carrier *was* derivable reached the compiler and failed there,
    /// which is 46s of the round-trip arm's 46.5s.)
    static func structurallyBlockedRecord(
        for entry: SemanticIndexEntry,
        context: RecordContext
    ) -> SurveyRecord? {
        guard let blocker = entry.structuralBlocker else { return nil }
        // A prefix for each cause, so `report` doesn't tell the reader to widen what is public (#880).
        let detail = switch StructuralBlocker.obstacle(named: blocker) {
        case .crossTypePair: "cross-type-pair: \(StructuralBlocker.crossTypePairReason)"
        case .namespaceCarrier: "namespace-carrier: \(blocker)"
        case .hiddenSubject: "not-a-candidate: \(blocker)"
        }
        return surveyErrorRecord(context, .architecturalCoveragePending, detail)
    }

    /// V1.89 lint pass — extracted from `surveyRecord(for:…)` so the
    /// per-entry survey worker stays under SwiftLint's 50-line cap.
    /// Classifies a non-zero `swift build` exit into either
    /// `.architecturalCoveragePending` (when the build output matches a
    /// known signature like "no such module" or "compiler crash") or
    /// `.measuredError` (everything else).
    static func surveyRecordForBuildFailure(
        buildOutput: VerifierSubprocess.Output,
        context: RecordContext,
        config: SurveyConfig? = nil
    ) -> SurveyRecord {
        if let detail = Self.architecturalPendingDetail(
            buildStdout: buildOutput.stdout,
            buildStderr: buildOutput.stderr,
            // Declaration sites, so a carrier the stub cannot IMPORT is told apart from one
            // no generator derives and from a tooling failure. Three different remedies.
            sourceFileByTypeName: config?.sourceFileByTypeName ?? [:]
        ) {
            return SurveyRecord(
                identityHash: context.identityHash,
                templateName: context.templateName,
                primaryFunctionName: context.primaryFunctionName,
                carrier: context.carrier,
                outcome: .architecturalCoveragePending,
                outcomeDetail: detail,
                tier: context.tier,
                subjectFingerprint: context.subjectFingerprint,
                lawDataFingerprint: context.lawDataFingerprint,
                target: context.target
            )
        }
        return SurveyRecord(
            identityHash: context.identityHash,
            templateName: context.templateName,
            primaryFunctionName: context.primaryFunctionName,
            carrier: context.carrier,
            outcome: .measuredError,
            outcomeDetail: BuildDiagnostics.surveyDetail(from: buildOutput),
            tier: context.tier,
            subjectFingerprint: context.subjectFingerprint,
            lawDataFingerprint: context.lawDataFingerprint,
            target: context.target
        )
    }

    /// V1.142.C — the auto-bridge both verify modes share (opt-in via
    /// `--emit-regression`): write a regression test per counterexample. Off by
    /// default so a full-index survey doesn't flood `Tests/Generated/`. A
    /// refutation that is not banked says why on stderr.
    @discardableResult
    static func bankRefutation(
        _ parsed: VerifyOutcome,
        entry: SemanticIndexEntry,
        packageRoot: URL,
        allShapes: [String: IndexedTypeShape],
        enabled: Bool
    ) -> URL? {
        guard enabled, case let .defaultFails(detail) = parsed else { return nil }
        return emitRegressionTest(
            entry: entry, detail: detail, packageRoot: packageRoot, allShapes: allShapes,
            diagnostic: PrintDiagnosticOutput().writeDiagnostic
        )
    }

    /// Translate the `VerifyOutcome` (from the parser) into a
    /// `SurveyRecord`'s outcome + detail.
    static func surveyRecord(
        from parsed: VerifyOutcome,
        context: RecordContext
    ) -> SurveyRecord {
        let outcome: SurveyOutcome
        let detail: String?
        var counterexample: String?
        var shrunkCounterexample: String?
        switch parsed {
        case let .bothPass(defaultTrials, edgeTrials, edgeSampled):
            outcome = .measuredBothPass
            detail = "defaultTrials=\(defaultTrials) edgeTrials=\(edgeTrials) edgeSampled=\(edgeSampled)"

        case let .edgePassTrapped(defaultTrials, trap):
            outcome = .measuredBothPass
            detail = VerifyEvidenceRecorder.trappedEdgePassDetail(defaultTrials: defaultTrials, trap: trap)

        case let .edgePassTimedOut(defaultTrials, timeout):
            outcome = .measuredBothPass
            detail = VerifyEvidenceRecorder.timedOutEdgePassDetail(defaultTrials: defaultTrials, timeout: timeout)

        case .edgeCaseAdvisory:
            outcome = .measuredEdgeCaseAdvisory
            detail = nil

        case let .defaultFails(failure):
            outcome = .measuredDefaultFails
            detail = "trial=\(failure.trial)"
            counterexample = failure.input
            shrunkCounterexample = failure.shrink?.minimal

        case let .error(reason):
            outcome = .measuredError
            detail = "parse-error: \(reason)"
        }
        return SurveyRecord(
            identityHash: context.identityHash,
            templateName: context.templateName,
            primaryFunctionName: context.primaryFunctionName,
            carrier: context.carrier,
            outcome: outcome,
            outcomeDetail: detail,
            tier: context.tier,
            counterexample: counterexample,
            shrunkCounterexample: shrunkCounterexample,
            subjectFingerprint: context.subjectFingerprint,
            lawDataFingerprint: context.lawDataFingerprint,
            target: context.target
        )
    }

    /// Map a `VerifyError` to a short human-readable detail string.
    static func detail(for error: VerifyError) -> String {
        switch error {
        case let .unsupportedCarrier(carrier, _):
            return "unsupported-carrier: \(carrier)"

        case let .unsupportedTemplate(template, _):
            return "unsupported-template: \(template)"

        case let .unsupportedPair(forward, _):
            return "unsupported-pair: \(forward)"

        case let .monotonicityDomainNotComparable(domain):
            return "monotonicity-domain-not-comparable: \(domain)"

        case let .carrierNotEquatable(carrier, template):
            return "carrier-not-equatable: \(carrier) (\(template))"

        case let .declinedByDesign(template, reason):
            // The reason rides on the row: `UnverifiableCause.declinedByDesign`'s remedy points
            // the reader at it, and the survey stream is read without the binary that wrote it.
            return "declined-by-design: \(template) — \(reason)"

        case let .deferredComposer(template, reason):
            // Its own prefix so `report` files a planned composer apart from a refusal.
            return "deferred-composer: \(template) — \(reason)"

        case let .staleIndexEntry(template, _, reason):
            // Stable prefixes for #701's two refusals: through `default` they began
            // "swift-infer verify: …", matched no `UnverifiableCause` prefix, and `report` filed
            // a re-index remedy and a permanent refusal alike as `unrecognised`.
            return "stale-index-entry: \(template) — \(reason)"

        case let .noInputToGenerate(template, primary):
            return "no-input-to-generate: \(template) (\(primary))"

        default:
            return error.description
        }
    }

    /// Per-entry context bundle to keep the worker signatures lean.
    struct RecordContext {
        let identityHash: String
        let templateName: String
        let primaryFunctionName: String
        let carrier: String?
        /// The index-time tier, carried onto every record so the stream is readable
        /// without its index. See `SurveyRecord.tier`.
        let tier: String?
        /// Carried so every survey record — verdict or decline alike — can stamp the
        /// persisted evidence with the body it was measured against.
        let subjectFingerprint: String?
        /// The body fingerprint folded with a `documented-range` row's bounds, or `nil` on every
        /// row whose law has no data outside its bodies. See `SurveyRecord.lawDataFingerprint`.
        let lawDataFingerprint: String?
        /// See `SurveyRecord.target`.
        let target: String?
    }

    static func recordContext(for entry: SemanticIndexEntry) -> RecordContext {
        RecordContext(
            identityHash: entry.identityHash,
            templateName: entry.templateName,
            primaryFunctionName: entry.primaryFunctionName,
            carrier: entry.typeName,
            tier: entry.tier,
            subjectFingerprint: entry.subjectFingerprint,
            lawDataFingerprint: entry.carriesLawData ? entry.evidenceFingerprint : nil,
            target: entry.target
        )
    }

    /// JSON-encode a single record and print it to stdout. One
    /// line per record — concat with `jq -s` to produce a top-level
    /// array.
    static func emit(_ record: SurveyRecord) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(record)) ?? Data()
        if let line = String(data: data, encoding: .utf8) {
            print(line)
        }
    }

    /// Settle members whose product edges name something the corpus does not
    /// vend, and return the rest.
    ///
    /// A bad edge fails **manifest loading**, which precedes every build — so
    /// `--product`-per-member does not isolate it and one such member takes the
    /// whole survey with it. Measured on swift-collections: a single `RopeModule`
    /// edge failed all 54 buildable entries, 53 of which were fine.
    ///
    /// Settled here alongside the composition-time declines, for the same reason
    /// they are: an entry that cannot reach a compiler should never acquire a
    /// target.
    static func settleUnresolvableProducts(
        _ members: [SharedVerifierPackage.Member],
        into collected: inout [SurveyRecord],
        quiet: Bool
    ) -> [SharedVerifierPackage.Member] {
        let split = SharedVerifierPackage.quarantiningUnresolvableProducts(members)
        for entry in split.quarantined {
            let record = surveyErrorRecord(
                recordContext(for: entry.member.entry),
                .architecturalCoveragePending,
                entry.reason
            )
            if !quiet { emit(record) }
            collected.append(record)
        }
        return split.usable
    }
}
