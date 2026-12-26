# SwiftPropertyLaws — the law kit

> **Status:** `reference` · **As of:** 2026-09-29


**Repo:** `~/xcode_projects/SwiftPropertyLaws` (`github.com/Joseph-Cursio/SwiftPropertyLaws`) ·
**Book home:** Chapters 13–14, Appendix A; law families surface in nearly every chapter.

> **As of 2026-09-29** · subject `SwiftPropertyLaws@e0926a9` (`v4.9.3`, equal to this repo's pin,
> which resolves `e0926a96`) · observer `SwiftInferProperties@16216624`
>
> *Previous reading: 2026-09-23 · subject `SwiftPropertyLaws@004b1dd` (`v4.8.0`) · observer
> `SwiftInferProperties@79d4baab`.*
>
> *Reading before that: 2026-08-25 · subject `SwiftPropertyLaws@cd5d543` (`v4.2.0`) · observer
> `SwiftInferProperties@4477c25f`.*
>
> ⚠ **The line above read `v3.28.0`, "equal to this repo's pin", and that had become FALSE** — the
> pin moved 3.28.0 → 4.0.0 → 4.1.0 → 4.2.0 while this doc asserted equality at the oldest of them.
> An equality claim is the one kind of statement in a reference doc that a reader will trust
> without checking, which is why it is the one worth re-checking first.
>
> Counts and measurements here are **dated and will rot**. Diagnoses, design rationale, and the
> reasons a decision was made **do not expire** — they were true when recorded and stay checkable.
> If the subject repo has moved, re-verify the numbers; don't re-litigate the prose.

<!-- doc-provenance date=2026-09-29 subject=SwiftPropertyLaws@e0926a9 version=4.9.3 observer=SwiftInferProperties@16216624 -->

> **2026-09-29 — scope of this re-verification.** 6 subject commits (`004b1dd..e0926a9`, v4.8.0 →
> v4.9.3; five merged PRs, #58–#62). **Re-checked by reading source and `git show`, nothing built or
> run:** the pin and its verifier twin, the strategist's evaluation order (`DerivationStrategy.swift`
> is byte-identical across the range, so its `file:line` citations hold), the product list (nine,
> unchanged), and every citation into a file the range touched. No law-suite or generator file
> changed — `PropertyLawKit` moved only under `Internal/` — so the 44 suites, `SetAlgebra`'s 19 and
> the curated-generator list hold by construction rather than by recount. The derivation rules that
> changed are in the dated note under *↑ Upstream*. **NOT re-taken**, same list as below.
>
> **2026-09-23 — scope of the previous re-verification.** 41 subject commits (`cd5d543..004b1dd`,
> v4.2.0 → v4.8.0). **Re-checked by reading source, nothing built or run:** the pin and its verifier twin,
> the product list, the `check…PropertyLaws` count, `SetAlgebra`'s law count, the Ring / deferral
> claims, the `DerivationStrategy` cases and evaluation order, the arity limit, the curated
> generators, every symbol and `file:line` citation, and the observer-side `ProtocolCoverageMap` /
> `KitCoverageLawLevelTests` / `KitEvidenceScoring` claims. Corrections are annotated in place.
> **NOT re-taken** (each needs a run over a corpus): 996 laws / 299 carriers / 5 execute; 180 of
> 351 carriers / 598 of 1,153 laws; `105 of 281` declines; the veto's 1-in-~300; `known-properties`'
> 71 vs the kit's 182.
>
> **2026-08-25 — scope of this re-verification, stated so it is not read as wider than it was.**
> **Re-verified: the PIN and the derivation-tier table.** The pin is `v4.2.0` in `Package.swift`
> and in `VerifierWorkdir.swiftPropertyLawsRequirement`, which agree and are guarded. The tier
> table below is unchanged by 4.2.0 — that release altered leaf *recognition*, not the tier order:
> `RawType(typeName:)` and `CompositeMemberParser` now accept a module-qualified spelling
> (`Swift.String` is `String`), which is what generated code writes. Measured downstream at 0 → 15
> executing rows on one subject and **one occurrence across the 20 measurement corpora** —
> `docs/measurements/module-qualified-leaf-spelling.md`.
> **NOT re-verified: every other count in this file.** 3 subject commits and three major versions
> separate this reading from the last, and re-checking the pin is not re-checking the numbers. The
> `1–10 member` arity note in particular predates a nesting change and is flagged rather than
> fixed, because fixing it needs a measurement nobody has taken.
>
> **2026-08-12 — scope of the previous re-verification.** The **pin** was re-checked and moved
> (`3.26.0` → `3.28.0`, resolving `14d89875` → `9a73903`), along with the guarded
> `VerifierWorkdir.swiftPropertyLawsRequirement`, which agrees.
>
> **Counted from `main` (`b59cdb4`), not from a feature branch.** The first draft of this note said
> the catalogue counts were carried because the local checkout sat on
> `access-provenance-and-syntax-generators`; it was then checked out to `main` and they were
> counted properly:
>
> | claim | verdict on `main` |
> |---|---|
> | `checkSetAlgebraPropertyLaws` runs **fifteen** laws | **holds** — 15 private `check…` functions, and the suite's own docstring says "Fifteen Strict-tier laws" |
> | union associativity is **not** among them | **holds** — no `associat` of any spelling in `SetAlgebraLaws.swift` |
> | `checkRingPropertyLaws` ships | **holds** |
> | `CommutativeGroup` / `Group action` still deferred | **holds** — both falsifier symbols are absent, so `DeferralFalsifierTests` stays green for the right reason |
> | `check<Protocol>PropertyLaws` entry points | **44** (newly counted; no prior figure to compare) |
>
> `main` is **2 commits past the `v3.28.0` tag** this repo resolves, so the pin is current and the
> tip is simply ahead of it — not a divergence to act on.
>
> Still carried and NOT re-measured: **996 laws over 299 carriers, of which 5 execute**. That is an
> observer-side figure from `ProtocolCoverageAudit` over a corpus this doc does not name, so
> re-running it would produce a number measured against a different population — the same
> incomparability that kept SwiftProjectLint's grep figures frozen this pass.


```
SwiftProjectLint ──▶ SwiftInferProperties ──▶ SwiftPropertyLaws ──▶ SwiftIdempotency
                            │                   run the laws
                            └── also DEPENDS on it (PropertyLawCore) ──┘
```

The kit is the only package in the toolchain that this repo relates to **in both directions**, and
that is the thing to hold onto. The pipeline diagram says "downstream" and the `Package.swift` says
"dependency" — both are true, and they are different products.

| direction | product | what crosses the boundary |
|---|---|---|
| **↑ upstream (build-time)** | `PropertyLawCore`, `PropertyLawSyntaxSupport` | `DerivationStrategist` — generator synthesis this repo must not reimplement |
| **↓ downstream (run-time)** | `PropertyLawKit` (+ opt-in products) | `check<Protocol>PropertyLaws` calls emitted into stubs and scaffolds |
| **↔ sideways (inference-time)** | neither — a *claim about* the kit | `ProtocolCoverageMap`'s veto, and `KitEvidence` reading its verdicts back |

**Pin:** `from: "3.28.0"` (`Package.swift:112`), resolving to `9a73903` / tag `v3.28.0` — currently
**equal to the kit's `HEAD`**. ⚠ **Re-verified 2026-09-23: now `from: "4.8.0"` (`Package.swift:112`),
resolving `004b1dde` / tag `v4.8.0`, which IS the kit's `HEAD` — equality holds again.**
✅ **Re-verified 2026-09-29: `from: "4.9.3"` (`Package.swift:112`), `Package.resolved` at `e0926a96` /
tag `v4.9.3`, again the kit's `HEAD`.** Read the pin from `Package.swift`, never from prose; this line has
been a full major version stale before.

### In and out, precisely

A library in **both** directions, with no CLI — so "consumes" and "produces" split by *when*, not by
*which side*. Build-time it hands this repo a generator; run-time it takes a generated stub and
returns a verdict.

| | what | shape |
|---|---|---|
| **consumes** *(build-time, ↑)* | a type and its shape | `DerivationStrategist` is called by `swift-infer`; the kit answers *"can I generate values for this?"* |
| **consumes** *(run-time, ↓)* | a compiled stub calling `check<Protocol>PropertyLaws` | plus a `Gen<T>` for the carrier |
| **produces** *(↑)* | a derivation strategy, or a refusal | the refusal is the signal — `no generator for carrier` is 105 of 281 corpus-wide declines |
| **produces** *(↓)* | pass / fail + a **counterexample** | printed by the stub; parsed back out of stdout by `VerifierSubprocess` |
| **produces** *(↔)* | the set of laws it *has* | read as `ProtocolCoverageMap` — a claim made **in this repo about the kit**, not an API |

**The `↔` row is the one that bites.** `ProtocolCoverageMap` is this repo's hand-maintained belief
about which laws the kit ships, and it **vetoes** proposals for laws the kit cannot run. Nothing
compiles the two together, so the kit gaining a law family does not automatically make it proposable —
the SetAlgebra suite went from 5 laws to 15 inside one stale-pin window, unnoticed. A veto keyed to a
stale belief is silent in the expensive direction: it suppresses laws that would now run.

---

## Products

Seven library products, and the split is a dependency-footprint decision, not a taxonomy:
⚠ **Re-verified 2026-09-23 at `004b1dd`: NINE, not seven.** The table below omits `PropertyLawSyntax`
(opt-in swift-syntax node generators, drags in **swift-syntax**; present since v3.28.0) and
`PropertyLawMinimalTypes` (weakest-legal `Sequence` / `Collection` / `BidirectionalCollection`
conformances for running a suite against something that is not `Array`; depends on `PropertyLawKit`
only; added v4.3.0, `3648cc0`). And `PropertyLawAsync`'s *drags in* cell is wrong: it depends on
**swift-async-algorithms** and **swift-clocks** (`Package.swift`, target `PropertyLawAsync`).

| product | purpose | drags in |
|---|---|---|
| `PropertyLawKit` | the law suites — the main line | `swift-property-based` only |
| `PropertyLawCore` | `DerivationStrategist` + the `TypeShape` value types | — |
| `PropertyLawSyntaxSupport` | SwiftSyntax → `TypeShape` | swift-syntax |
| `PropertyLawMacro` | `@PropertyLawSuite` | swift-syntax macros |
| `PropertyLawComplex` | edge-biased `Complex` generators | **swift-numerics** |
| `PropertyLawCollections` | the swift-collections catalog, incl. model-based `HeapLaws` | **swift-collections** |
| `PropertyLawAsync` | `AsyncSequenceLaw`, virtual-time `TimedAsyncLaw` | — |

The three opt-ins exist so `PropertyLawKit` keeps a **zero swift-numerics / swift-collections
footprint** (⚠ **2026-09-23: five opt-ins now** — `Complex`, `Syntax`, `Collections`,
`MinimalTypes`, `Async` — same posture, now also keeping swift-syntax and async-algorithms out).
This repo consumes `PropertyLawCore` + `PropertyLawSyntaxSupport` as build
dependencies (⚠ **2026-09-23: incomplete** — two non-test targets, `SwiftInferMacro` and
`SwiftInferKitEvidence`, also depend on `PropertyLawKit`; the test targets add `PropertyLawMacro`), and emits `PropertyLawComplex` into *generated* stubs' imports — it is not a dependency
of this package. `SeededStubEmitter.swift:101` carries the base import set
(`ComplexModule`, `Foundation`, `PropertyBased`, `PropertyLawComplex`, `RealModule`);
`DoubleEdgeCaseStub` deliberately omits it.

**44 `check…PropertyLaws` suites** ship today (`grep -rho 'public func check[A-Za-z]*PropertyLaws'`,
2026-08-03; ✅ **still 44 at `004b1dd`** — but that grep prints **65** lines, one per public
overload, so the 44 needs a `| sort -u`) — the stdlib conformance protocols, the owned algebraic chain (`Semigroup` → `Ring`),
the interaction-invariant harnesses of Chapters 19/23–24, and the collection/async families.

**`Ring` is no longer deferred** — `checkRingPropertyLaws` ships. Still deferred kit-side:
`CommutativeGroup`, `Group acting on T`.

---

## ↑ Upstream: `DerivationStrategist`, and the rule not to reimplement it

PRD §11 and CLAUDE.md both state it as a standing decision: **generator inference delegates to
SwiftPropertyLaws. Call `DerivationStrategist`; don't reimplement.**

The reason is in the strategist's own doc — the macro and the discovery plugin *already* both call it
with their own SwiftSyntax-built `TypeShape` and emit identical generator text. A third caller
inventing its own derivation would make three tools that disagree about what `Gen<YourType>` is.

`DerivationStrategy` is the returned decision, and the tier order is PRD §5.7's priority list:

| case | when |
|---|---|
| `userGen` | the user defined `T.gen()` — just reference it |
| `caseIterable` | `Gen<T?>.element(of: T.allCases).compactMap { $0 }` (the Optional is load-bearing) |
| `rawRepresentable(RawType)` | lift the raw generator through `init(rawValue:)` with `compactMap` for sparse spaces |
| `enumCases(cases:)` | every case's payload resolves — `Gen.oneOf` over per-case generators |
| `memberwiseArbitrary(members:)` | every stored property resolves — `zip(…)` through the synthesized memberwise init |
| `initializerBased(arguments:)` | a user `init` suppressed the memberwise one; compose per-argument and honour labels |
| **`todo(reason:)`** | **nothing matched** |

⚠ **Re-verified 2026-09-23 at `004b1dd`: the seven cases hold, but the table is not the order
`DerivationStrategist.strategy(for:)` evaluates them in** (`DerivationStrategy.swift:154–215`):
`userGen` → `caseIterable` → `memberwiseArbitrary` → `initializerBased` → **stateless** →
`enumCases` → `rawRepresentable` → `todo`. `enumCases` before `rawRepresentable` is load-bearing and
the source says why (a `rawRepresentable` filter can fail to terminate). The **stateless** tier is new
since the last reading (`0305bca`, v4.7.0): a memberless struct derives as `Gen.always(T())`, returned
as `.initializerBased(arguments: [])` — no new case.

> **2026-09-29 — three rule changes inside `initializerBased`, v4.9.0 → v4.9.3.** Still seven cases,
> same order; what moved is which initializer that tier picks and which types reach it
> (`InitializerBasedDerivation.swift`, `…+CollectionPreference.swift`).
>
> - **A `Sendable` class now derives through its initializer** (v4.9.0, `d6a9ec3`). The guard was
>   `kind == .struct`; it is now `.struct || isSendableClass` (`TypeShape.swift`, bare or
>   `@unchecked Sendable`), because `PropertyBackend.check` requires `Input: Sendable`. Each draw
>   calls the init, so every trial gets a fresh instance. Actors and the stateless tier stay
>   struct-only, and a non-`Sendable` class's `.todo` now names the missing conformance instead of
>   *structs only*. Same release: `Substring` is a known value type (`091ad4d`).
> - **A text-literal initializer is declined** (v4.9.2, `149cc2e`): one parameter labelled
>   `unicodeScalarLiteral`, `extendedGraphemeClusterLiteral` or `stringLiteral` joins the
>   `isDeclined` reasons. The compiler calls those with source text; `BigUInt`'s force-unwraps a
>   decimal parse and trapped on nearly every draw. Integer, float and boolean literal inits are kept.
>   Found here — `docs/measurements/mutation-check-new-subjects.md` (9 BigInt baselines and 14 census
>   stubs trapped).
> - **A collection initializer is preferred over its single-element form** (v4.9.3, `15e59fe`): when
>   an accepted one-parameter `init(x: T)` has a *later* one-parameter `init(xs: [T])` (or
>   `Array<T>`) that is not declined and derives, the collection form wins. Deliberately only that
>   exact pair, so no other type's choice moves; a declined collection form leaves the scalar one.
>   Measured here as a same-mutant-set A/B — `docs/measurements/mutation-reach.md`: BigInt's relational
>   laws killed **35 → 58** of 97 mutants, and **0 of 943** funnel stub files changed.
>
> The tier-6 docstring still says it *"picks the first captured initializer"*, which v4.9.3 made
> approximate — stale in the subject, not here.

**The arity cliff is real and worth knowing:** memberwise derivation supports **1–10 members**, and
11+ falls through to `.todo` — because `swift-property-based` ships `zip` overloads up to 10-arity.
⚠ **Re-verified 2026-09-23 by reading the source — the cliff is at 100, not 10**, and was already
before the 2026-08-25 reading (`f137a4e`, an ancestor of `cd5d543`). `memberwiseMemberLimit =
memberwiseArityLimit²` (`DerivationStrategy.swift:148`): 11–100 members compose by **nested** `zip`
(`MemberwiseEmitter.swift:77`), the guard is `storedMembers.count <= memberwiseMemberLimit`
(`DerivationStrategy.swift:265`), and 101+ is the `.todo` (`TodoReason.swift:118`; ⚠ **`:143` at
`e0926a9`**, moved by the class branch in the note above). The 10-limit still
binds **per enum-case payload** (`EnumPayloadDerivation.swift:55`). ⚠ The kit's own docstrings still say
10 at `DerivationStrategy.swift:21` and `:242` — stale in the subject, not here.
That is an engine limit surfacing as a kit limit surfacing as a `.todo` in your stub.

**`.todo` is the boundary, not a failure.** It emits a deliberate compile error pointing at where the
user provides `gen()`, plus a `TodoReason` diagnostic that names the *specific* reason by type kind,
so the reader knows whether to add a `gen()` or restructure the type. In this repo's vocabulary a
`.todo` is what `scaffold` renders as a `<#…#>` placeholder, and it is the honest edge of automation
— §14.2.2 in the book.

Consumed here through `TypeShapeBuilder`, `IndexedTypeShape`, `CarrierKindResolver`,
`FunctionScanner`, `MemberBlockInspector` — the recipe's `expression` reaches verify as a **string**,
and composers read the generator solely from `recipe.expression`.

---

## ↓ Downstream: the kit runs the laws

Two emitters generate calls **into** the kit:

**1. Verify stubs.** `VerifierWorkdir` builds a throwaway SwiftPM package per suggestion, whose
manifest carries `VerifierWorkdir.swiftPropertyLawsRequirement` — currently `"3.28.0"`
(⚠ **2026-09-23: `"4.8.0"`, `VerifierWorkdir+KitPin.swift:64`, equal to `Package.swift:112`**;
✅ **2026-09-29: `"4.9.3"`, same line, still equal**;
⚠ **2026-12-26: `"4.10.0"`, and no longer equal**, see below),
**equal to this package's own pin and guarded by `VerifierWorkdirKitPinTests`.**

> **The verifier's kit pin must equal this package's own.** A `--corpus-module` survey resolves both
> in one graph; disjoint major ranges make *every* entry report `measured-error: build-failed`, which
> reads as an architectural limitation rather than a broken manifest. Never write the version as a
> literal in a mode arm — that is exactly how it drifted a full major version.

> **2026-12-26 — the rule is now *covers*, not *equals*.** This package declares 4.16.0, because
> `KitEvidenceRecorder` reads `PropertyLawViolation.allResults`, new in 4.15.0; the verifier stays at 4.10.0. A kit
> from 4.11.0 on needs swift-syntax 603, so a verifier with a higher floor can't resolve beside a
> corpus on 602. The guard asks for the same major version, never above this package's.

> **2026-09-29 — a budget below one trial is now refused** (v4.9.1, `7ff07de`). `.custom(trials: 0)`
> used to run nothing and report `.passed`; a negative count trapped the backend's `0..<trials`.
> Both law drivers now return a `.failed` result naming the budget (`Internal/CheckPreflight.swift`),
> and the backend clamps to `max(trials, 0)`. Found by a `measure-non-negativity` law this repo
> proposed for `trialCount` — the seam working in the ↓ direction and coming back ↑.

**2. `scaffold-kit-suites`.** `KitSuiteEmitter` — the interesting one, because it exists to close a
gap the veto created:

> The kit's suites cover **996 laws over 299 carriers**, of which **5 execute.** The gap was never a
> missing capability — `ProtocolCoverageMap`'s veto suppresses each of those laws with a message that
> *names* the call and generates nothing. It tells you the test exists and leaves you to type ~299
> call sites.

Its constraint is derivability, measured before it was built: `check<Protocol>PropertyLaws` takes
`using generator:` with **no default**, so every suite needs a `Generator<Value, _>`, and
`DerivationStrategist` derives one for **180 of 351** covered carriers (51%), covering **598 of
1,153** laws. The other half emit **commented out**, carrying the kit's own `.todo` reason — because
emitting them live produces a file that does not compile, and omitting them silently reports half the
work as all of it (the "no silent caps" failure). It does **not** guarantee the live half compiles:
`Value: Sendable` is not always visible from a `TypeShape`, and a carrier may be `private`. Output is
a draft for review; nothing writes it into a build.

The standing argument for emitting at all is independent of running: *a law you can read is a claim
you can disagree with* — and `fixtures/equatable-signal` measured exactly the case where `Equatable`'s
laws pass on a broken type.

---

## ↔ Sideways: claims *about* the kit, made inside this repo

This is where the bugs live, because these are assertions about a package the project may not even
depend on, and for a long time nothing checked them.

### `ProtocolCoverageMap` — the veto

Suppresses a law when a conformance means the kit already checks it, so the reader is not
double-reported. Three findings worth carrying:

**1. The veto's premise was unchecked.** `assumedKitCoverage` takes only
`(summary, inheritedTypesByName)`; no path reads `Package.swift` for SwiftPropertyLaws. So the veto is
unconditional while the coverage it assumes is conditional on adoption — and the failure is silent in
the worst way, because *a veto that prevents double-reporting looks exactly like nothing to report*.
`ProtocolCoverageAudit` makes it visible; `wasExercised` alone cannot separate "the kit never ran"
from "it ran elsewhere" (the log's **emptiness** is what tells them apart).

**2. Measured 2026-08-01, the veto is close to a no-op.** Running `discover` with it disabled returns
*identical* output on five of six corpora, and `SwiftPropertyLaws` 20 vs 21 — **1 suggestion out of
~300.** That kills the Daikon-flood argument for auditing rather than un-vetoing, and simultaneously
kills the case *for* un-vetoing.

**3. 13 of 56 `(key, law)` claims were false** (`SwiftInferProperties/docs/measurements/protocol-coverage-law-drift.md`, kit `4a2dada`).
The live one: `checkSetAlgebraPropertyLaws` runs fifteen laws (⚠ **nineteen since v4.3.0, `7f59361`**
— four paired-mutation laws, `formUnionMatchesUnion` etc.; still no associativity) and **union
associativity was not one of them** — yet the map claimed it, a template emitted it, and a green test *pinned the suppression as
correct*. **Both halves are now fixed**, and the current source shows it — `"SetAlgebra"` lists six
laws with union associativity gone (⚠ **2026-09-23: ten** — the four paired-mutation properties were
claimed 2026-09-08 against kit 4.4.0, `ProtocolCoverageMap.swift:150–158`), and the comment records `equatableBase` removed 2026-08-02
because `checkSetAlgebraPropertyLaws` does not delegate to `checkEquatablePropertyLaws`.
`KitCoverageLawLevelTests` now verifies all 17 keys law-by-law against a 27-row (⚠ **2026-09-23: 31
rows**, the same four paired-mutation entries; 17 keys holds)
`KnownProperty → [kit law identifier]` table, with delegation **read** from
`await check<Parent>PropertyLaws` rather than re-derived from Swift's conformance graph.

Still open, in order: `Self` resolution in `assumedCoverageSignal` (deliberately last — resolving it
makes the map live *including* any remaining false claims), a behavioural companion to the guard, and
the under-claim direction (`SetAlgebra` claims 6 of 15, `Strideable` 1 of 12). ⚠ **2026-09-23:
`SetAlgebra` now claims 10 of 19; `Strideable` 1 of 12 holds** (4 own + 4 `Comparable` + 4
`Equatable`, by delegation).

### `KitEvidence` — the kit's verdicts feeding back

The toolchain was one-way: `discover` proposed, the kit ran, and nothing came back — even though the
kit's verdicts are the **only executed evidence anywhere**. The asymmetry of the fix is argued rather
than assumed: `==` correctness is the Equatable laws' *job*, so inference is entitled to **assume** it.

| kit result | effect on score | why |
|---|---|---|
| no evidence | unchanged | the normal case |
| **passed** | score-**neutral** provenance | a sound `==` does not make `f(f(x)) == f(x)` truer; it makes testing it meaningful |
| **refuted** | **−45** (`KitEvidenceScoring.refutedOracleWeight`) | the assumption inference relied on is measured false, and every `==`-shaped law about that carrier inherits the problem |

**Demote, never veto** — the reader needs the prerequisite, not an empty run. Three measured
exclusions: Heuristic-tier failures, `.expectedViolation`, and `Comparable.totalOrder`. And the
demotion **can hide its own explanation** — `−45` on a 70-point pick lands at 25, below the default
cut — so the diagnosis is emitted as a run-level warning **before** the cut. Reporting on survivors
would guarantee silence in exactly the case worth reporting.

---

## The generator story, and where it actually lives

Worth being precise, because Appendix C is:

- **`swift-property-based` (Lennard Sprong, external)** owns `Gen`, `propertyCheck`, the shrinkers,
  `.fixedSeed` replay, and **~42 generator families / ~75 factory overloads** plus ~10 combinators.
  This is the engine, and every package above sits on it.
- **The kit adds about nine curated generators** — the Foundation types the engine lacks (`uuid`,
  `url`, `data`, `decimal`) and the edge-biased numerics (`doubleWithNaN`, `floatWithNaN`,
  `boundedForArithmetic`, `PropertyLawComplex.edgeCaseBiased`). ⚠ **2026-09-23: all present, plus
  `date` (`FoundationGenerators.swift:26`), `unicodeScalar` and `asciiScalar`
  (`StdlibGenerators.swift:29`, `:99`)** in `PropertyLawKit` — and the opt-in `PropertyLawCollections`,
  `PropertyLawSyntax` and `PropertyLawMinimalTypes` products each carry generator files of their own,
  so "about nine" undercounts by whatever one decides those are.
- **The kit's real generator contribution is not a catalog but `DerivationStrategist`** — it
  *synthesizes* a `Gen<YourType>` per type rather than shipping one.

**A seeding trap the kit already hit, found by pointing this toolchain at it.** `doubleWithNaN` and
`floatWithNaN` drew their finite values from `Double.random(in:)` — the **system** RNG, invisible to
a seed. NaN *positions* replayed; the values did not, so a FloatingPoint law failing on an ordinary
value could not be reproduced from the seed it failed under. **Nothing caught it**: both generators
run on every suite, and *a law that holds does not care whether its inputs are reproducible*. Found by
SwiftProjectLint's `Non-Injected Nondeterminism` rule; guarded by `NaNGeneratorSeedingTests`,
including the assertion that finite values **actually vary** — a constant would satisfy every replay
assertion and destroy the generator. `PropertyLawComplex.edgeCaseBiased()` deliberately keeps its
unseeded finite path and now says so at the call site.

---

## Traps

- **`measured-bothPass` means "no counterexample in the generated domain," not "the property
  holds."** A derived generator is tuned for coverage of the *type* and is silently mistuned for
  coverage of the *law*. Anything whose failure needs two values to **collide** — merge tie-breaks,
  cache-key collisions, dedup, key injectivity — is invisible. Narrow the alphabet deliberately and
  say so in a comment.
- **The map's claims are about a package the reader may not depend on.** A veto firing and a clean
  bill of health are indistinguishable from the output.
- **`Semigroup: []` and `CommutativeMonoid` are placeholders**, not coverage — the protocols were
  considered and no template emits the property. *Add the entry WITH the template, not before.*
- **Suite granularity is not law granularity.** `KitCoverageDriftTests` passed green through all 13
  false claims because every assertion worked at the *suite* level and none opened the
  `Set<KnownProperty>` on the value side. Its own comment named the failure it could not see.
- **`.multiplicativeInverse → []` is deliberate** — the enum carries it for symmetry, no kit law
  implements it, and the empty list *is* the assertion.
- **Parsing the kit's law identifiers: do not require a closing quote.** `Codable`'s is interpolated
  (`"Codable.roundTripFidelity[\(codec)]"`), and a stricter pattern read as *the kit ships no Codable
  law*.
- **A third catalog belongs in this join.** `known-properties`' 71 executable stdlib laws overlap the
  kit's 182 by ~40% with nothing between them — it independently asserts set union associativity as
  known-true, the exact law the false claim said the kit ran. The two catalogs together would have
  caught that defect the day it was written.

---

## Where to look

| question | file |
|---|---|
| the derivation tiers and the 100-member arity cliff (10 per enum payload) | `SwiftPropertyLaws/Sources/PropertyLawCore/DerivationStrategy.swift` |
| what a `.todo` tells the user | `…/PropertyLawCore/DerivationStrategist+TodoReason.swift` |
| the products and their dependency footprints | `SwiftPropertyLaws/Package.swift` |
| the kit's own running notes (NaN seeding, codegen fixes) | `SwiftPropertyLaws/CLAUDE.md` |
| **the pin, and how the verifier's must cover it** | `SwiftInferProperties/Sources/SwiftInferCLI/VerifierWorkdir+KitPin.swift`, `VerifierWorkdirKitPinTests` |
| emitting kit suite calls, and the 51% derivability bound | `SwiftInferProperties/Sources/SwiftInferCLI/KitSuiteEmitter.swift` |
| the veto, key by key | `SwiftInferProperties/Sources/SwiftInferCore/ProtocolCoverageMap.swift` |
| whether the veto's premise is true | `SwiftInferProperties/Sources/SwiftInferCore/ProtocolCoverageAudit.swift` |
| whether the claims are true **law by law** | `SwiftInferProperties/docs/measurements/protocol-coverage-law-drift.md` |
| kit verdicts feeding back into scoring | `SwiftInferProperties/Sources/SwiftInferCore/KitEvidence*.swift` |
| does the emitted suite catch a real bug? | `SwiftInferProperties/docs/plans/kit-suite-backtest-plan.md` — Arm 1 is a measured HIT |
| the sibling packages | `docs/design-internal/swiftprojectlint.md`, `swifteffectinference.md` |
| vocabulary — *Strategist / generator recipe*, *Stub*, *Outcome* | `docs/design-internal/glossary.md` § Verify |
