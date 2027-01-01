/// A signal that already knows **not to measure** the property in a survey, for a reason
/// that has nothing to do with whether a generator exists for the carrier.
///
/// ## Why this is a separate concept from a low score
///
/// Some counters demote a suggestion because it is *unlikely*. A few say that the law
/// can't be run, or that running it over a whole index tells nobody anything. `verify`
/// finds the first kind out by trying, and then reports whatever error it happens to
/// hit first, which is not the reason.
///
/// **Only the survey reads it.** `verify --suggestion` tries whatever it is asked for, and
/// `--replay-only` tries a pair of two types whose counterexample was recorded.
///
/// Measured 2026-08-05: all 45 cross-module `round-trip` pairs in this repo's index
/// were filed as `unsupported-carrier: <CarrierName>` — *no generator derives this
/// carrier*. That reads as a **carrier-reach gap**, and it is not one: even a
/// perfect generator would not have made `PeerProposal.canonicalLawName` resolve, because
/// the inverse half lives on a different type in a different module. (Since #875 the index
/// records that type, and the call resolves.) The carrier is beside the point.
///
/// **The cost of that mislabelling is demonstrated, not hypothetical.** It is what
/// produced the claim *"round-trip's zero is carrier reach"* in the whole-corpus
/// survey write-up, and a proposal to spend effort on generators. A census that
/// misattributes 45 rows to reach points work at the wrong constraint — the same
/// failure `docs/measurements/verify-carrier-reach-census.md` records for a different cause
/// (*"a census that forgets to thread `allShapes` invents a carrier problem
/// two-thirds of which is the harness"*).
///
/// ## What this deliberately does NOT do
///
/// It does not suppress the row, change its score, or save any build. **Nothing
/// builds for these entries today** — `buildStubBundle` throws before
/// `runSwiftBuild` is reached, so the survey already declines them for free. The
/// only thing that changes is *which reason the census records*, which is the whole
/// value: an honest denominator, not a faster run.
///
/// ## Adding a case
///
/// The bar is that trying is pointless, not merely likely to fail. A counter that means
/// "probably wrong" belongs in the score, where a reader can overrule it. Keep it short —
/// every entry here is a claim that verify's own answer would have been less informative.
/// `crossTypeRoundTripPair` no longer meets the first half of that; see `blockingKinds`.
public enum StructuralBlocker {

    /// Signal kinds whose firing keeps a law out of a survey.
    ///
    /// **`crossTypeRoundTripPair` was here because the law could not be run, and stays as a
    /// decision (#875).** Its detail says *"property cannot type-check across distinct
    /// containing types"*. That was true of the call verify wrote, which put both functions on
    /// the first type, and not of the law: verify now calls each on its own, and
    /// `--suggestion` tests such a pair. The survey still leaves it out, because every version
    /// of a codec is paired with every other, and nearly all of those pairs were never meant to
    /// fit together. Two types that do say they are a pair, a writer and a reader or a shared
    /// `@Discoverable(group:)`, don't raise the signal, and the survey runs them.
    /// `subjectNotVisibleToTests` joined on 2026-08-09 and meets the bar in the strictest
    /// way available: the law is not merely unlikely to type-check, the test target cannot
    /// NAME the symbol. `discover` already said so in prose — *"NO TEST CAN RUN THIS LAW AS
    /// WRITTEN"* — and `verify` built the stub anyway and filed the result as `build-failed`,
    /// an instrument-failure bucket for a fact known before the build started (§9.2 of
    /// `docs/measurements/roadtest-self-dogfood-2026-08-08.md`).
    ///
    /// It changes the recorded REASON, not the outcome: these entries decline either way.
    /// That is the same contribution `crossTypeRoundTripPair` makes and the same one this
    /// type's doc calls the whole value — an honest denominator.
    static let blockingKinds: Set<Signal.Kind> = [.crossTypeRoundTripPair, .subjectNotVisibleToTests]

    /// A carrier that is a **caseless enum** — a namespace, not a value.
    ///
    /// Swift does not permit adding cases to an enum in an extension, so
    /// `kind == .enum && enumCases.isEmpty` is not "cases we failed to read", it is
    /// definitively a type with **no inhabitants**. No generator can exist, and telling a
    /// reader to write `static func gen() -> Generator<Namespace, _>` asks for a function
    /// that cannot return.
    ///
    /// **Measured (`roadtest-self-dogfood-2026-08-08.md` §9.9):**
    /// `SamplingSeed.derive(fromIdentityHash:)` reported `unsupported-carrier: SamplingSeed`,
    /// which reads as a generator gap and is not one. `SamplingSeed` is
    /// `public enum SamplingSeed { public struct Value { … } ; public static func … }` — the
    /// containing type of a `static` function, and `RoundTripTemplate` takes
    /// `forward.containingTypeName` as its carrier. That is right for an INSTANCE method,
    /// where the containing type is the value being round-tripped, and wrong for a static on
    /// a namespace.
    ///
    /// **Why this declines rather than re-attributing, in general.** The obvious repair — use
    /// the forward function's parameter type — is ambiguous for a round trip, which has two
    /// legitimate carriers depending on which direction the stub runs (`g(f(a)) == a`
    /// generates `A`; `f(g(b)) == b` generates `B`). "A caseless enum has no values" needs no
    /// such choice and cannot be wrong.
    ///
    /// **The one shape that IS re-attributed: `(T) -> T` both ways** — see
    /// `endomorphicNamespaceRoundTripDomain`. When both halves map `T` to `T`, `A` and `B` are
    /// the same type, so the ambiguity above does not arise and the parameter type is the only
    /// carrier there is. Found on a toy codec (`enum Slug { static func encode(_: String) ->
    /// String; static func decode(_: String) -> String }`, 2026-11-24): `verify --suggestion`
    /// measured the pair over `String` and found its planted bug, while `--all-from-index`
    /// filed the same entry as `not-a-candidate` here, so the survey could never find it. Every
    /// other namespace round trip — `SamplingSeed`'s `String -> Value` included — still
    /// declines, which is this arm's job.
    ///
    /// **The enum-cases field must be populated for this to be sound.** It was dropped from
    /// the index once, and an enum whose cases had gone missing would look caseless here —
    /// see `IndexedTypeShape.EnumCase`, which records that bug and its fix. If that
    /// regresses, this arm turns a hung verifier into a silent decline, which is quieter but
    /// no more correct.
    public static func caselessEnumCarrier(_ shape: IndexedTypeShape?) -> String? {
        guard let shape, shape.kind == .enum, shape.enumCases.isEmpty else { return nil }
        return "carrier `\(shape.name)` is a caseless enum — a namespace with no values, "
            + "so no generator can exist for it"
    }

    /// The carrier a `round-trip` pair over a namespace really quantifies over, or `nil` to keep
    /// the namespace (and so `caselessEnumCarrier`'s decline).
    ///
    /// Re-attributes ONLY the unambiguous shape: both halves are non-generic static functions of
    /// one parameter whose signature is exactly `(T) -> T` — no `async`, no `throws`, no
    /// `inout` — with the same `T`, and `T` is a value type rather than another namespace or the
    /// owner itself (`Self`). Each guard keeps the general case declining, as
    /// `caselessEnumCarrier` documents:
    /// - **`T -> U` with `U != T`** is the two-carrier ambiguity, and stays declined;
    /// - **an instance method** cannot live on a caseless enum's values, there being none;
    /// - **empty `parameterTypeNames`** means *not recorded* (an index from before the field),
    ///   which is no evidence of the shape;
    /// - **a caseless `T`** would only move the decline from one namespace to another.
    ///
    /// The `T` it returns is what `verify --suggestion` already generated for this entry
    /// (`roundTripDomainCarrier` reads the forward's single parameter type), so survey mode and
    /// suggestion mode now measure the same law.
    public static func endomorphicNamespaceRoundTripDomain(
        templateName: String,
        ownerShape: IndexedTypeShape?,
        evidence: [Evidence],
        shapeNamed: (String) -> IndexedTypeShape?
    ) -> String? {
        guard templateName == "round-trip",
              let ownerShape, caselessEnumCarrier(ownerShape) != nil,
              evidence.count == 2,
              let domain = evidence[0].parameterTypeNames.first, !domain.isEmpty,
              domain != "Self", domain != ownerShape.name
        else { return nil }
        let endomorphic = evidence.allSatisfy { half in
            !half.isInstanceMethod
                && half.genericParameters.isEmpty
                && half.inoutParameterIndices.isEmpty
                && half.parameterTypeNames == [domain]
                && half.signature == "(\(domain)) -> \(domain)"
        }
        guard endomorphic, caselessEnumCarrier(shapeNamed(domain)) == nil else { return nil }
        return domain
    }

    /// The reason to record for an entry, or `nil` when nothing structural blocks it.
    ///
    /// Returns the signal's own `detail` rather than a re-spelling: the counter
    /// wrote the sentence, and a second wording would drift from it. The exception is a pair
    /// of two types, whose detail explains a score, and with a reason that isn't why the
    /// survey leaves the pair out. It comes last: `verify --suggestion`, its remedy, can't run a
    /// pair with a private function either.
    public static func reason(among signals: [Signal]) -> String? {
        let blocking = signals.filter { blockingKinds.contains($0.kind) }
        guard let signal = blocking.first(where: { $0.kind != .crossTypeRoundTripPair }) ?? blocking.first else {
            return nil
        }
        return signal.kind == .crossTypeRoundTripPair ? crossTypePairReason : signal.detail
    }

    /// Why a survey leaves out a pair of functions of two types.
    public static let crossTypePairReason = "the two functions belong to different types, and "
        + "nothing says that the types are a pair, so the survey does not test them together"

    /// What kind of reason a row's `structuralBlocker` gives, as each has its own remedy.
    public enum Obstacle: Sendable, Equatable {
        /// `crossTypePairReason`.
        case crossTypePair
        /// The subject is private.
        case hiddenSubject
    }

    /// Reads the text, since that is what the index keeps. An index from before #875 has the
    /// signal's own detail for a pair of two types.
    public static func obstacle(named blocker: String) -> Obstacle {
        let crossTypeOpenings = [
            crossTypePairReason, "Cross-type round-trip pair", "The two halves live in different types",
        ]
        return crossTypeOpenings.contains(where: blocker.hasPrefix) ? .crossTypePair : .hiddenSubject
    }
}
