# Design: composition-action slice 3 — `IdentifiedActionOf<Child>`

> **Status:** `shipped` · **As of:** 2026-08-07


> **Slice 3 is COMPLETE: 3a killed by measurement, 3b + 3c shipped (3b 2026-07-04,
> 3c 2026-07-05).** The recount (below)
> killed 3a (0 real reach — all real ids are UUID) and landed **3b** (canned id +
> payload-free child). **3c** (depth-bounded payload-bearing / recursive child
> action, `maxChildDepth = 2`) followed — ~0 added real reach as the recount
> predicted, but it completes construction for payload-only children (composing
> slice 4) and proves the self-recursion termination bound. See the "Recount
> results" section and the slice-2 entry in `docs/design/tca-determinism-followups.md`.

Design note for follow-up item 2, slice 3 (`docs/design/tca-determinism-followups.md`).
Slices 1 (`PresentationAction`) and 2 (`Result<_, any Error>`) are built; this
note works out slice 3 before any code, because it is categorically harder than
1–2 and forces two net-new capabilities plus a genuine precision decision. No
implementation is proposed as landed here — this is a scoping + sequencing
record, in the spirit of `tca-determinism-verify-scope.md` and the cycle-123/124
Phase-B decision records.

> **That paragraph is the doc's original premise and stopped being true on
> 2026-07-05**, when 3c landed; the banner above is the current state. It is kept
> because the *sequencing* it argues for is what the recount then overturned, and
> the "Recommendation" section at the foot is likewise the pre-3c recommendation,
> preserved as the record of what was recommended rather than what was done.
> **It misfiled the doc on 2026-08-07** — read literally, "no implementation is
> proposed as landed here" says *plan*, and the doc was moved to `docs/plans/` on
> that basis without checking the code. A stale framing sentence outranked a
> correct banner four lines above it.

## Why slice 3 is not "one more branch"

Slices 1 and 2 worked because the wrapped payload had a **universal canned
construction that needs nothing from the wrapped type**:

- `PresentationAction<T>` → `.dismiss` — a payload-free case that always exists,
  independent of `T`.
- `Result<_, any Error>` → `.failure(CancellationError())` — a canned
  type-erased error, independent of `Success`.

Both are one-liners in `compositionGenerator(for:action:)`
(`ActionSequenceStubEmitter+PayloadConstructibility.swift`) because the emitter
only ever needs the payload's **type-name string** and a fixed literal.

`IdentifiedActionOf<Child>` has no such escape hatch. It is a typealias:

```swift
public typealias IdentifiedActionOf<R: Reducer> = IdentifiedAction<R.State.ID, R.Action>

public enum IdentifiedAction<ID: Hashable & Sendable, Action> {
    case element(id: ID, action: Action)
}
```

The **only** case is `.element(id:action:)`. To construct one, the emitter must
synthesize *two* values that both depend entirely on `Child`:

1. an **ID value** of type `Child.State.ID`, and
2. a valid **child action** of type `Child.Action` — which is itself a
   composition target (the recursion the follow-ups doc flags).

Neither is expressible in the current one-line pattern.

## The two net-new capabilities (neither exists today)

### A. Threading child candidates into the emitter

The emitter's input is a single `ReducerCandidate`
(`ActionSequenceStubEmitter.Inputs.candidate`), and an `ActionCaseInfo` carries
only `{ name: String, payloadTypes: [String] }`. For an
`IdentifiedActionOf<Child>` payload, the emitter sees the *string*
`"IdentifiedActionOf<Child>"` and nothing about `Child`.

`VerifyInteractionPipeline.resolveAndEmit` (`VerifyInteractionPipeline.swift:45`)
resolves a single `matched` candidate and builds `Inputs` from it. The full
`[ReducerCandidate]` set (`deduped`) is right there at the call site but is
**not** threaded through. To recurse into `Child.Action`, the emitter needs
access to `Child`'s discovered candidate (its `actionCases`). So slice 3 is the
first slice that must widen `Inputs` (or a companion lookup) beyond the single
candidate.

Precedent: cycle 132 already recorded that a nested `child(Child.Action)` case is
"Phase B non-derivable → excluded." Slice 3 is the identified-array variant of
exactly that exclusion, so lifting it is a deliberate widening of the disclosed
excluded set, consistent with the ratified relaxed-partial-exploration posture
(cycle 124) — no new *precision* principle, but real new *plumbing*.

### B. Synthesizing an ID value (`Child.State.ID`)

There is no universal canned `ID` literal the way `.dismiss` / `CancellationError()`
were universal. Two sub-problems:

1. **The ID type is not captured.** `ReducerCandidate` has `stateTypeName` but no
   `State.ID`. Discovery would need to record the child's ID type — from an
   `Identifiable` `var id: X`, an explicit `typealias ID = X`, or the
   `IdentifiedArrayOf<Child>` element's `id` keypath. This is the **same State
   introspection slice 4 (`BindingAction<State>`) needs**, so building it here
   pays for both.

2. **Only some ID types are cheaply defaultable.** `RawType` (PropertyLawCore)
   recognizes `Int/String/Bool/Double/Float` + sized integers — so an `Int` id
   defaults to `0`, a `String` id to `""`. It does **not** recognize `UUID`,
   which is the single most common TCA `IdentifiedArray` id type. `UUID` is still
   constructible with a **canned deterministic literal**
   (`UUID(uuidString: "00000000-0000-0000-0000-000000000000")!`), analogous to
   slice 2's canned error — but that is a hand-added special case, not something
   `RawType` gives us. Tagged / custom `ID` types (`Tagged<Child, UUID>`, a
   struct id) remain non-defaultable and stay excluded.

## The semantic subtlety that reframes the ROI

Even once `.element(id:action:)` is constructed, **it no-ops against the
zero-value initial State.** `.forEach` (and `IdentifiedArray` reducer
composition) looks the element up by `id`; against the emitter's default/empty
initial State there is *no* element with our canned id, so TCA runs no child
reducer and returns `.none`. The transition is deterministic and green — but it
exercises **nothing in the child**. It adds action-space *breadth* (the case is
no longer "excluded") without behavioral *signal*.

Extracting real signal would require **seeding State** with an element whose id
matches the canned id — a materially bigger change (constructing a `Child.State`
value and inserting it into the parent's `IdentifiedArray`), which is squarely
the value-type–synthesis work cycle 123 measured at low reach (~2/99). So:

> Slice 3's honest near-term value is *disclosure-set reduction* (fewer
> `excluded:` cases in the partial-exploration annotation), not new
> counterexample-finding power for determinism.

This should be stated plainly in the slice's verdict annotation, exactly as
cycles 124–125 required the excluded set to be disclosed.

> **Done 2026-12-24, and it was not only a wording gap.** The verdict said nothing
> until then, and the case counted as fully covered. It now reads `partly tried:
> rows (only one .element)`, and such a pass no longer lifts the
> cardinality / biconditional pin or reaches `docc`.

## Reach reality-check

Cycle 123 counted `nested-X.Action = 72` as the biggest blocker, but that bucket
is **all** nested-action wrappers — plain `Child.Action` via `Scope`,
`PresentationAction` (already slice 1), and `IdentifiedActionOf` via `.forEach`.
`IdentifiedActionOf` alone is some fraction of 72. Before committing to the full
build, a one-off recount over the road-test corpus (how many cases are
specifically `IdentifiedActionOf<_>` / spelled-out `IdentifiedAction<_, _>`,
and of those how many have an `Int`/`String`/`UUID` id vs. a custom id) would
size the actual payoff. **Recommended pre-work: measure before building.**

## Proposed sub-slice breakdown

Land incrementally; each sub-slice is independently green and testable.

- **3a — plumbing + recognizer, `Int`/`String` id only, no recursion.** Thread
  the child `[ReducerCandidate]` (or a `name → candidate` map) into `Inputs`.
  Recognize `IdentifiedActionOf<Child>` / `IdentifiedAction<ID, Action>`, resolve
  `Child`'s candidate, require (i) a defaultable `RawType` id and (ii) a
  **payload-free** child case (depth-0, no recursion yet), and emit
  `Gen.always(.rows(.element(id: 0, action: .someFreeCase)))`. Everything else
  stays excluded + disclosed. New unit tests; extend the composition corpus with
  an `Int`-id `.forEach` parent + trivial child; one measured `bothPass`.

- **3b — canned `UUID` id.** Add the zero-UUID literal path so `UUID`-id
  identified arrays (the common case) are recognized. Unit + corpus row.

- **3c — depth-bounded recursion for the child action.** Reuse
  `constructibleCases` / `compositionGenerator` on `Child.Action` to pick a
  constructible non-payload-free child action (raw, `PresentationAction`,
  `Result`, or a *nested* `IdentifiedActionOf`). **Depth bound is mandatory** —
  the corpus already contains a self-recursive `Nested` reducer (`.forEach` over
  `Self()`); an `IdentifiedActionOf<Self>` would recurse forever without a bound.
  Propose depth ≤ 2, then fall back to "child excluded." Unit tests for the
  bound (self-recursive child terminates) + a two-level corpus row.

Splitting this way keeps the risky recursion (3c) off the critical path: 3a+3b
already retire the disclosure-set-reduction goal for the common id shapes.

## Test / corpus plan (per sub-slice)

Mirror slices 1–2:

- **Unit** — extend `ActionSequenceCompositionPayloadTests`: recognizer returns
  the right generator for `Int`/`String`/`UUID` ids; returns `nil` for a custom
  id or an unresolvable child; recursion terminates at the depth bound.
- **Corpus** — extend `Tests/Fixtures/tca-composition-payload-corpus/` with a
  self-contained `.forEach` parent + child (no custom `DependencyKey`, so it
  co-compiles against CA alone, per the curation rule in follow-up item 4).
- **Measured** — extend `CompositionPayloadCorpusMeasuredTests` with a
  `measured-bothPass` proving the emitted `.element(id:action:)` compiles against
  CA and drives a deterministic (no-op) transition. `.subprocess`-tagged,
  6.3.3-gated, ~68–71s like the existing rows.

## Open questions for sign-off

> **All four are answered (annotated 2026-08-07); this section is the record of
> what was asked, not a live sign-off.** Q1 — yes: 3b shipped
> (`IdentifiedActionResolver`), so disclosure-set reduction was judged to earn the
> plumbing. Q2 — done, and it changed the plan; see the next section, which killed
> 3a outright. Q3 — accepted: the canned zero-UUID is at
> `ActionSequenceStubEmitter+PayloadConstructibility.swift:97`. Q4 — **slice 3
> paid**, not slice 4: the ID type is captured as `ReducerCandidate.stateIDTypeName`,
> labelled "Item 2 slice 3" at its declaration, with `decodeIfPresent` so pre-slice-3
> persisted records still decode.
>
> Left unmarked, a heading like this reads as *awaiting your decision* when the
> decisions were taken a month earlier — the same failure as the "Recommendation"
> section below and as slice 3c's stale summary. **A settled question and an open
> one look identical until someone writes down which it is.**

1. **Is disclosure-set reduction alone worth the plumbing?** Given the no-op
   semantics, 3a–3b buy "fewer excluded cases," not new bug-finding. Acceptable,
   or hold until State seeding makes the transitions load-bearing?
2. **Recount first?** Run the `IdentifiedActionOf`-specific reach measurement
   before building, so the sub-slice effort is sized against real payoff.
3. **UUID canned literal** — is a fixed zero-UUID acceptable as a "canned
   constructible" in the same spirit as `CancellationError()`, or does it read as
   too magic?
4. **State/ID introspection ownership** — build it here (slice 3 pays) or as a
   shared prerequisite landed with slice 4 (`BindingAction<State>`), which also
   needs State introspection?

## Recount results (Q2) — done, and it revises the recommendation

The `tca-10`/`tca-25` road-test corpora are not checked into this repo, so the
recount was run over the faithful at-scale real-TCA source: Point-Free's own
**Examples + CaseStudies tree** (the local `swift-composable-architecture`
checkout), cross-checked against the in-repo faithful copies in
`Tests/Fixtures/tca-examples-corpus/`.

**8 `IdentifiedActionOf<Child>` cases** in the real Examples tree; **zero**
spelled-out `IdentifiedAction<_, _>`:

| # | Case | Child | `State.ID` | Defaultable? | Payload-free child case? |
|---|------|-------|-----------|--------------|--------------------------|
| 1 | `CounterList.counters` | Counter | *none visible* (`var count = 0`) | ✗ | — |
| 2 | `Nested.rows` | Nested | **UUID** | 3b canned | ✓ `addRowButtonTapped` — **self-recursive** |
| 3 | `Favoriting.episodes` | Favoriting | **UUID** | 3b | ✓ `buttonTapped` |
| 4 | `CityMap.cityMaps` | DownloadComponent | **UUID** | 3b | ✓ `buttonTapped` |
| 5 | `VoiceMemos.voiceMemos` | VoiceMemo | URL (computed) | ✗ | — |
| 6 | `iOS17 IdentifiedList.rows` | ObservableBasicsView.Feature | **UUID** | 3b | ✓ many |
| 7 | `iOS16 IdentifiedList.rows` | BasicsView.Feature | **UUID** | 3b | ✓ |
| 8 | `Todos.todos` | Todo | **UUID** | 3b | ✗ — child is **only** `binding(BindingAction)` |

**ID distribution: UUID 6/8 (75%), URL 1, none-visible 1, `Int`/`String` 0/8.**

Consequences for the sub-slices:

- **3a (Int/String id) has ZERO reach.** No real reducer uses an `Int`/`String`
  `IdentifiedArray` id — they are all `UUID`. The originally-recommended
  "land 3a only" would recognize nothing. The Int/String `RawType` path is
  speculative and must not be the standalone deliverable.
- **3b (canned zero-UUID) is the actual minimal honest increment — reach ≈ 5/8.**
  UUID id + a constructible payload-free child both hold for Nested, Favoriting,
  CityMap, and the two Integration Features. Excluded: Todo (child is pure
  `BindingAction` → slice 4), VoiceMemo (URL id), Counter (no visible id).
- **3c (depth-bounded recursion) adds 0 reach on this corpus** and only
  introduces the self-recursive-`Nested` termination hazard — every reachable
  UUID case already has a payload-free child, so depth-0 suffices (Nested
  included: pick `addRowButtonTapped`, don't recurse). Confirmed low-value; defer.
- **The no-op-against-empty-State caveat is confirmed empirically**: all 8 are
  `.forEach` over an initially-empty `IdentifiedArray`, so every constructed
  `.element(id:action:)` no-ops. Even 3b's 5/8 buys disclosure-set reduction,
  not new counterexample-finding signal — exactly the ROI reframe above.

## Recommendation (revised by the recount)

> **This is what was recommended, not what happened — 3c was built the next day.**
> The recommendation below to *"keep 3c deferred"* was made on the recount's
> evidence (0 added real reach + the recursion hazard) and then **overtaken**:
> slice 3c shipped as `23de8e4` (2026-07-05), one day after 3b, as
> `IdentifiedActionResolver.maxChildDepth = 2` with recursive descent at
> `IdentifiedActionResolver.swift:127` and two termination arms in
> `IdentifiedActionResolverTests` (`depthBoundTerminates`, plus the
> payload-free-base-case arm that proves recursion is not entered when a base
> case exists). The reach prediction held — 3c bought ~0 added real reach — but
> it was built anyway for two reasons the recount did not weigh: it completes
> construction for payload-only children, which slice 4 composes, and it proves
> the self-recursion termination bound rather than leaving it as a hazard.
>
> Left unmarked, a section titled **Recommendation** is the first thing a reader
> skims to, and this one said *defer* about work that had already landed —
> **the banner at the top of this file and the sign-off section below both
> already record 3c as shipped, so the doc contradicted itself twice over.**
> Same shape as the stale slice-3c summary CLAUDE.md documents: the detail was
> maintained, one summary was not, and a summary is what gets quoted.

Skip 3a as a standalone (0 real reach) and build **3b directly**: recognize
`IdentifiedActionOf<Child>` / `IdentifiedAction<ID, Action>`, resolve `Child`'s
candidate, require a defaultable id (`UUID` via the canned zero-UUID literal;
`Int`/`String` via `RawType` folded in for free) **and** a payload-free child
case, and emit `Gen.always(.<case>(.element(id: <id>, action: .<childFreeCase>)))`
— no recursion. Everything else stays excluded + disclosed, and the verdict
annotation states the no-op-against-empty-State caveat. Keep **3c deferred**
(confirmed 0 added reach + the recursion hazard). This holds the cycle-124
posture (widen the constructible subset, disclose the rest) without overbuilding
recursion for reach that isn't there.
