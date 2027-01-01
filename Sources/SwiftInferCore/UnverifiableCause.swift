/// Why an `architecturalCoveragePending` record did not run — read back off the `detail`
/// string the verify path wrote.
///
/// ## The defect this closes
///
/// `report` printed one tip under the Unverifiable count:
///
/// > *an Unverifiable pick means the strategist has no generator for its carrier. Add
/// > `static func gen() -> Gen<T>` for that type in your target …*
///
/// Measured on `SwiftFormatRuleStudioCore` (`docs/measurements/exploratory-swiftformatrulestudio.md`
/// §5.1), the 18 Unverifiable records split **9 `unsupported-template`, 6 subject-not-visible,
/// 2 instance-method-shape, 1 `unsupported-carrier`**. The advice addressed the cause behind
/// **one row of eighteen**, and the fix it prescribed would move nothing else — a reader who
/// followed it would write a `gen()` and watch the number not change.
///
/// This is the glossary's own standing warning, shipped as user-facing guidance:
/// *"`unsupported-carrier` is nearly always the wrong suspect. It reads like the obvious
/// bottleneck and measures at ~4%. Reading that constant and believing it produced a wrong
/// plan once already."* The same mistake, one layer out — and this time told to the user.
///
/// ## Reading a string, and the cost of that
///
/// `VerifyEvidenceRecord.detail` is documented as *"short human-readable detail"*, and this
/// parses it. That is a real coupling: the producers
/// (`VerifyCommand+AllFromIndexRecords`, `VerifyCommand+ArchitecturalPendingDetail`) can
/// change a prefix and silently reclassify everything to `.unrecognised`.
///
/// **It is chosen over threading a structured cause through the evidence format** because the
/// format is persisted: adding a field means every record written before today has it absent,
/// so the reader needs a string fallback regardless. Better one parser than a parser plus a
/// migration. `UnverifiableCauseTests` pins each prefix against the constant that writes it,
/// so a producer that renames one fails there rather than degrading a user-facing count.
///
/// ## Unrecognised is a case, not a default
///
/// A detail this enum does not recognise becomes `.unrecognised` and is **reported as such**,
/// never folded into the largest bucket or dropped from the total. Silently bucketing an
/// unknown cause under a known one is how the original defect read as true: a confident
/// attribution is worse than an admitted gap, because only the second prompts a look.
public enum UnverifiableCause: String, Sendable, Equatable, CaseIterable {

    /// No composer exists for the template. The law was proposed, scored and shown; nothing
    /// can run it. **Not the reader's to fix** — this is a gap in swift-infer.
    case unsupportedTemplate

    /// The carrier type resolves to no generator. The `gen()` hook is the remedy, and this is
    /// the *only* cause it addresses.
    case unsupportedCarrier

    /// A two-function template's pairing did not resolve.
    case unsupportedPair

    /// The subject is `private`/`fileprivate`, so no test can name it — not even under
    /// `@testable`. One keyword, and it is the reader's to change.
    case subjectNotVisible

    /// The law pairs functions of two types that nothing marks as a pair (#875). The survey leaves
    /// it out and `verify --suggestion` tests it. Filed under `subjectNotVisible` it told the
    /// reader to widen a function that is already public.
    case crossTypePair

    /// The law would have to generate a value of an enum with no cases. Filed under
    /// `subjectNotVisible` until #880, with the advice to widen a function that is already public.
    case namespaceCarrier

    /// The instance-method shape is not one the emitter can call.
    case instanceMethodShape

    /// `a ≤ b ⟹ f(a) ≤ f(b)` needs an ordered domain and this one is not.
    case monotonicityDomainNotComparable

    /// The law compares values with `==` and the carrier is not `Equatable`.
    ///
    /// **A third answer, because the two it replaces were both wrong** — measured on GRDB
    /// (`docs/plans/inverse-pair-identity-element-composers-scope.md`), where 31 rows reported
    /// `unsupported-template` for `inverse-pair` and `identity-element`.
    ///
    /// `unsupportedTemplate` says *a gap in swift-infer; nothing you write unblocks these*,
    /// which is true of the composer and misses the point: **no composer would help**, because
    /// the law it would emit cannot be written. `inverse-pair` fires precisely WHEN the carrier
    /// is not `Equatable` — that is its reason for existing, since `RoundTripTemplate` vetoes
    /// exactly there — so a composer for it is chasing a law that is unstatable by
    /// construction.
    ///
    /// `unsupportedCarrier` is worse: its remedy says *add a `gen()`*, and a generator changes
    /// nothing here. Sending a reader to write one is the `Gen<T>` mistake again — advice that
    /// cannot work, on the most-shown channel.
    ///
    /// Modelled on `monotonicityDomainNotComparable`, which is the same shape one capability
    /// over: a law needing an ordered domain against a carrier that has none.
    case carrierNotEquatable

    /// Verify does not measure this template, by a recorded decision (`DeliberateVerifyDecline`).
    ///
    /// **A fourth answer, because `unsupportedTemplate` promised a composer that is not coming**
    /// (#701). Its remedy says *a gap in swift-infer*, which reads as work queued; for
    /// `sorted-output` and `marker-dispatch` a composer was weighed and refused — they are
    /// characterisation laws, and verify re-reads the law from the code it runs against, so a
    /// pass is by construction and would promote to Verified. The reason is on the row's detail,
    /// and the remedy points there rather than restating one template's case. A deferral is NOT
    /// this cause: see `deferredComposer`.
    case declinedByDesign

    /// Verify does not measure this template yet: a composer is planned
    /// (`VerifyError.deferredComposer`, #701; today `input-order-independence`).
    ///
    /// **Split from `declinedByDesign` because that remedy is a permanent refusal** — *a
    /// decision, not a missing composer* — and filed there a deferral read as a law verify will
    /// never measure. The row's detail says what the composer waits on and what ends the wait.
    case deferredComposer

    /// The index entry predates a column its law needs (`VerifyError.staleIndexEntry`, #701):
    /// `documented-range`'s bounds or `emptiness-agreement`'s measure shape. Its own cause
    /// because its remedy is the one no other cause has — re-run `swift-infer index` — and
    /// filed as `unrecognised` it told the reader nothing could be done.
    case staleIndexEntry

    /// The subject takes no input, so the law is one value and not a property over a domain
    /// (`VerifyError.noInputToGenerate`, #701). Permanent like `declinedByDesign`, but kept
    /// apart because that remedy sends the reader to the accepted stub, and `accept` writes none
    /// for this shape.
    case noInputToGenerate

    /// The detail did not match any known prefix — or there was none. Reported, never merged.
    case unrecognised

    /// Classify one record's `detail`.
    ///
    /// Prefix-matched rather than equality-matched: most details carry a payload after the
    /// category (`"unsupported-carrier: ConfigModel"`), and the payload is the part that
    /// varies per row.
    public static func classify(detail: String?) -> Self {
        guard let detail else { return .unrecognised }
        // Order matters only in that `unsupported-pair` must not be reached by a prefix of
        // `unsupported-template`; they share no prefix, so this is a plain first-match.
        for (prefix, cause) in prefixes where detail.hasPrefix(prefix) {
            return cause
        }
        return .unrecognised
    }

    /// The `detail` prefixes each cause is written with, paired with the cause.
    ///
    /// An array rather than a dictionary so the match order is stated rather than incidental.
    static let prefixes: [(String, Self)] = [
        ("unsupported-template", .unsupportedTemplate),
        ("unsupported-carrier", .unsupportedCarrier),
        ("unsupported-pair", .unsupportedPair),
        ("not-a-candidate", .subjectNotVisible),
        ("cross-type-pair", .crossTypePair),
        ("namespace-carrier", .namespaceCarrier),
        ("instance-method-shape-not-supported", .instanceMethodShape),
        ("monotonicity-domain-not-comparable", .monotonicityDomainNotComparable),
        ("carrier-not-equatable", .carrierNotEquatable),
        ("declined-by-design", .declinedByDesign),
        ("deferred-composer", .deferredComposer),
        ("stale-index-entry", .staleIndexEntry),
        ("no-input-to-generate", .noInputToGenerate),
    ]

    /// Short label for a count breakdown.
    public var label: String {
        switch self {
        case .unsupportedTemplate: "no composer for the template"
        case .unsupportedCarrier: "no generator for the carrier"
        case .unsupportedPair: "pairing unresolved"
        case .subjectNotVisible: "subject not visible to tests"
        case .crossTypePair: "functions of two different types"
        case .namespaceCarrier: "the type is an enum with no cases"
        case .instanceMethodShape: "instance-method shape"
        case .monotonicityDomainNotComparable: "domain not ordered"
        case .carrierNotEquatable: "carrier has no equality"
        case .declinedByDesign: "not measured by verify, by design"
        case .deferredComposer: "verify composer planned, not built yet"
        case .staleIndexEntry: "index entry predates its law's data"
        case .noInputToGenerate: "subject takes no input"
        case .unrecognised: "unrecognised"
        }
    }

    /// What the reader can actually do — or an honest statement that they cannot.
    ///
    /// **Two of these say the reader cannot fix it, and that is the point.** The tip this
    /// replaces implied every Unverifiable row was one `gen()` away. Naming a tool gap as a
    /// tool gap is more useful than prescribing work that will not move the number.
    ///
    /// ## The carrier remedy said `Gen<T>` until 2026-08-14, and that does not compile
    ///
    /// `Gen` is `public enum Gen<Value> {}` — an uninhabitable namespace holding static
    /// factories. Nothing can return one. The real type is
    /// `Generator<T, some SendableSequenceType>`, which is exactly what the KIT has always
    /// told people to write (`SwiftPropertyLaws/PropertyLawCore/DerivationStrategist+TodoReason.swift`,
    /// `PropertyLawMacro`'s documented shape). Two tools in one toolchain gave contradictory
    /// instructions for the same task, and the wrong one was downstream.
    ///
    /// **Note what is NOT wrong: `Gen<Int>.int(in:)` in EXPRESSION position is correct** and
    /// every emitted recipe uses it (`StrategistDispatchEmitter+OCRecipes`). The defect was
    /// only ever `Gen<T>` in RETURN-TYPE position, in this one string.
    ///
    /// **Scale.** This is the most-shown remedy on unfamiliar code — 138 rows on GRDB and 18
    /// on swift-format, against 5 on this repo. It is invisible from inside, because nobody
    /// working here needs to be told how to write a generator.
    ///
    /// **Found by following it literally**, which is the one thing no test in either repo
    /// does. It is issue #256's class exactly — a refusal advertising `--extra-import`, a flag
    /// that does not exist — and #256's guard (`RefusalFlagVocabularyTests`) cannot catch it,
    /// because that asserts every `--flag` parses and this is a type name.
    /// `GenAdviceCompilesTests` closes the gap by reading the signature out of the kit.
    ///
    /// The advice also hid a real adoption cost it now states: a `gen()` returning a
    /// `Generator` needs `import PropertyBased`, so following it makes swift-property-based a
    /// dependency of the *production* target under test.
    public var remedy: String {
        switch self {
        case .unsupportedTemplate:
            "no composer exists for that template, so nothing can run the law — a gap in "
                + "swift-infer, not in your code. Nothing you write unblocks these."

        case .unsupportedCarrier:
            "add `static func gen() -> Generator<T, some SendableSequenceType>` for that "
                + "carrier — an extension works even for external types "
                + "(e.g. `extension BigUInt { static func gen() … }`). It needs "
                + "`import PropertyBased`, so the target you are testing takes "
                + "swift-property-based as a dependency."

        case .unsupportedPair:
            "the template needs a second function and could not resolve it; check both halves "
                + "are declared on the same type."

        case .subjectNotVisible:
            "the subject is `private`/`fileprivate`, so no test can call it — not even with "
                + "`@testable import`. Widen it to `internal`, or lift the logic into a type "
                + "of its own."

        case .crossTypePair:
            "most pairs of functions from two types were never meant to fit together, so a survey "
                + "leaves them out. Test one that was with `swift-infer verify --suggestion <hash>`. "
                + "A survey does try a writer and a reader, such as `FlagsEncoder` and "
                + "`FlagsDecoder`, and two functions with the same `@Discoverable(group:)`."

        case .namespaceCarrier:
            "an enum with no cases has no values, so there is nothing to generate. Two static functions "
                + "in one, such as `encode` and `decode`, are tested over the first one's parameter, if "
                + "each takes one argument and neither is generic, throws, or is `async`."

        case .carrierNotEquatable:
            "the law compares values with `==` and this carrier is not `Equatable`, so there "
                + "is no law to run — not a missing composer and not a missing generator. "
                + "Neither writing a `gen()` nor waiting for swift-infer changes it. Give the "
                + "type an `Equatable` conformance if equality is meaningful for it, or read "
                + "the row as the structural observation it is."

        case .declinedByDesign:
            "verify does not measure this law, for the reason recorded in the row's detail — a "
                + "decision, not a missing composer. The accepted, checked-in stub is where the "
                + "law runs; nothing about the subject unblocks it here."

        case .deferredComposer:
            "a composer for this law is planned and not built yet; the row's detail says what it "
                + "waits on and what ends the wait. Until it exists, the accepted, checked-in stub "
                + "runs the law."

        case .staleIndexEntry:
            "the index entry was written before swift-infer recorded what this law needs, and "
                + "verify will not guess it. Re-run `swift-infer index --target <X>` to repopulate it; nothing "
                + "about the subject needs to change."

        case .noInputToGenerate:
            "the subject takes no input — a static member with no parameters — so the law is "
                + "one value, not a property over a domain, and there is nothing to generate. "
                + "`accept` writes no stub for it either; read the value against its doc comment."

        case .instanceMethodShape:
            "the emitter cannot call that instance-method shape — a gap in swift-infer, not "
                + "in your code."

        case .monotonicityDomainNotComparable:
            "`a ≤ b ⟹ f(a) ≤ f(b)` needs an ordered domain, and this carrier has none."

        case .unrecognised:
            "no category was recorded — run `swift-infer query` for the row's own detail."
        }
    }
}
