import Foundation

/// `VerifyError`'s user-facing text, split out of `SwiftInferCommand.Verify.swift`.
///
/// Mechanical: the enum's cases and its `description` grow together and the file hit the
/// 400-line cap. The rationale for each case lives with the case, in the declaration; what
/// moved here is only the rendering.
///
/// **Every message names a remedy, or says there is none.** That distinction is the point of
/// several of these strings — `carrierNotEquatable` and `monotonicityDomainNotComparable` both
/// exist to stop a reader being sent to write a `gen()` that cannot help.
public extension VerifyError {

    /// The user-facing message for this error, naming a remedy or saying there is none.
    var description: String {
        switch self {
        case let .suggestionNotFound(prefix, closest):
            let suffix = closest.isEmpty
                ? ""
                : ". Nearest known hashes: \(closest.joined(separator: ", "))"
            return "swift-infer verify: no suggestion found with identity-hash prefix '\(prefix)'\(suffix)"

        case let .ambiguousPrefix(prefix, matches):
            return "swift-infer verify: identity-hash prefix '\(prefix)' is ambiguous — "
                + "matches \(matches.count) entries: \(matches.joined(separator: ", ")). "
                + "Lengthen the prefix to disambiguate."

        case let .notInTarget(hash, target, others, toIndex):
            return "swift-infer verify: the index has no row for \(hash) in target '\(target)', only in "
                + "\(others.joined(separator: ", ")). "
                + (toIndex.map { "It states this law too: run `swift-infer index --target \($0) --include-possible`." }
                    ?? "It doesn't state this law, or re-export the module of just one of those. Name one of those.")

        case let .indexMissing(path):
            return "swift-infer verify: SemanticIndex not found at \(path.path). "
                + "An explicit --index-path is used as-is. Run `swift-infer index "
                + "--target <X>` to build it (reindex-on-demand covers only the default path)."

        case let .indexEmpty(path):
            let location = path.map { "at \($0.path)" } ?? "(default path)"
            return "swift-infer verify: SemanticIndex \(location) has zero entries. "
                + "Run `swift-infer index --target <X>` to populate it."

        case let .unsupportedCarrier(carrier, expected):
            let expectedList = expected.joined(separator: ", ")
            return "swift-infer verify: no generator could be derived for carrier type "
                + "'\(carrier)', so there is no domain to quantify over. Carriers reachable "
                + "today: \(expectedList). The gate is a generator, not a release: this clears "
                + "when `DerivationStrategist` derives one for the type, or when the kit ships "
                + "it. A SwiftSyntax node needs no flag — the kit's PropertyLawSyntax is linked "
                + "into the verifier automatically when your own package depends on "
                + "swift-syntax. One declining anyway means either your package does not (an "
                + "Xcode project or a --sources run has no manifest to read), or the carrier is "
                + "generic or collection-shaped and takes the composite path instead."

        case let .buildFailed(exitCode, diagnostics):
            // `diagnostics` is already the extracted cause — see
            // `BuildDiagnostics`, and note that `swift build` puts compile
            // errors on *stdout*, which is why this used to print nothing.
            let snippet = diagnostics.isEmpty ? "(none captured)" : diagnostics
            return "swift-infer verify: `swift build` in the verifier workdir failed with "
                + "exit code \(exitCode). Compiler diagnosis:\n\(snippet)"

        case let .runnerCrashed(reason):
            return "swift-infer verify: verifier did not finish: \(reason)"

        case let .unsupportedTemplate(template, expected):
            let expectedList = expected.joined(separator: ", ")
            return "swift-infer verify: template '\(template)' has no verify composer, so its "
                + "law is proposed but never executed. Templates that execute: \(expectedList). "
                + "The gate is a composer arm, not a release: a template becomes verifiable once "
                + "it is named in all of `TemplateName.verifiable`, the composer switch, "
                + "`resolveFunctionCalls` and `RenderShape.byTemplateName` — missing one is "
                + "silent, and differently silent each time."

        case let .unsupportedPair(forward, supported):
            let supportedList = supported.joined(separator: ", ")
            return "swift-infer verify: forward-side function '\(forward)' is not in the curated "
                + "round-trip pair list, so nothing names its inverse. Curated forwards: "
                + "\(supportedList). The list is curated because a round-trip pair cannot be "
                + "recovered from one entry — contrast `.missingPairedFunction`, where the pair "
                + "IS reconstructible and the remedy is re-indexing."

        case let .missingPairedFunction(template, primary):
            return "swift-infer verify: the '\(template)' entry for '\(primary)' records no "
                + "second function, so its law has nothing to compare against. This template "
                + "reconstructs its pair from the index rather than a curated list, and the "
                + "index persisted second-half names for round-trip only before 2026-08-08. "
                + "Re-run `swift-infer index` to repopulate the entry."

        case let .staleIndexEntry(template, primary, reason):
            return "swift-infer verify: the '\(template)' entry for '\(primary)' was indexed "
                + "without what its law needs: \(reason). Verify will not guess it, because a "
                + "guess emits a call that may not compile. Re-run `swift-infer index --target <X>` "
                + "to repopulate the entry."

        case let .noInputToGenerate(template, primary):
            return "swift-infer verify: '\(primary)' takes no input — a static member with no "
                + "parameters — so the '\(template)' law has nothing to generate: it is one "
                + "value, not a property over a domain. `accept` declines it for the same reason. "
                + "Read the value against its doc comment directly."

        case let .invalidArguments(reason):
            return "swift-infer verify: \(reason)"

        case let .carrierNotEquatable(carrier, template):
            return "swift-infer verify: the `\(template)` law compares values with `==`, and "
                + "carrier '\(carrier)' is not `Equatable` — so there is no law to run. This "
                + "is not a missing composer and not a missing generator: neither would help, "
                + "because the property cannot be written. `inverse-pair` in particular fires "
                + "only for non-Equatable carriers by design, since `round-trip` covers the "
                + "Equatable case. Add an `Equatable` conformance if equality is meaningful "
                + "for this type, or read the suggestion as a structural observation."

        case let .declinedByDesign(template, reason):
            return "swift-infer verify: '\(template)' is not measured by verify, by design: "
                + "\(reason). This is a decision, not a missing composer; the law runs where "
                + "`accept` wrote it."

        case let .deferredComposer(template, reason):
            return "swift-infer verify: '\(template)' is not measured by verify yet — a composer "
                + "is planned, and it waits on this: \(reason). Until then the accepted, "
                + "checked-in stub runs the law."

        case let .monotonicityDomainNotComparable(domain):
            return "swift-infer verify: monotonicity domain '\(domain)' is not Comparable, so "
                + "`a ≤ b ⟹ f(a) ≤ f(b)` has no input ordering to quantify over. The "
                + "monotonicity stub orders the domain with `min`/`max`; a non-Comparable "
                + "domain is architecturally inapplicable, not a measurement gap."
        }
    }}
