# What would a purity veto cost?

> **Status:** `measured` · **As of:** 2026-11-12
> ⚠ **Re-taken 2026-09-17 — read that section first.** The broad arm re-prices; **the witness-scoped arm can no longer be priced by any survey**, so its verdict below stands as a dated 2026-08-18 result, and the suite now prices the COMPLEMENT — the rows scoping spares — which is fully recorded ([#514](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/514), resolved 2026-09-18).

> ⚠ **Re-taken 2026-10-06 with construction facts wired in.** (head `c432f691` · SEI `f2ea8d6` · before = main `67f77e54`, same pin) **No arm moved with the table** — configured
> and unconfigured agree on every figure. New code only: the broad arm removes 24 → 25, the
> witness-scoped arm 11 → 12 (still unpriceable post-veto).

> ⚠ **Extended 2026-11-12 to the two paths that bypassed it — read *Two paths around the veto*.**
> TestLifter's promoted rows and the `--seeds` fallbacks reached the stub writers without the
> veto. Closed with the same predicate, they move **3 lifted rows** (all real impurities) and
> **13 determinism laws withheld, 2 regained** over 87 seeded targets of the pinned corpus. **10 of
> the 13 rest on `ReducerPurityAnalyzer`'s name tokens** (a type named `Effect`, a call named
> `.run`), not on an impurity: the template veto already suppresses those subjects' laws on the
> same evidence. None of this is counted by `theShippedVetoMatchesTheScope`, which still prices the
> template path alone.

> ⚠ **Re-taken 2026-11-13 at SEI `ba3624d` (before = `main` at `409b595b`, SEI `5fbee6f`).** Both arms grew by
> one row: the broad arm 35 → 36 removed, the witness-scoped arm 21 → 22 (still unpriceable). The new row is
> `predicate :: waitForExit`. SEI #31's `c273160` refutes `VerifierSubprocess.waitForExit` through its
> base-less `.now() + timeout`, a true refutation: the function blocks on a child process and signals it. The
> 2026-09-17 key priced that law while its subject still read pure, as `inert`, so it is the one scoped row
> with an outcome. `theScopedArmIsUnpriceable` excuses it by name (`refutedAfterTheKey`) and fails if the
> excuse ever goes stale. Nothing refuted or passed is lost.

Re-derivable at any time — `PurityVetoPrecisionMeasuredTests` *is* the harness, and
`make batch2` runs it.

`docs/measurements/purity-refactoring-reach.md` measured the veto's **population** and
said outright that its precision was not measured. This is that measurement, and it
follows this repo's standing rule for a candidate veto: **score it against the laws that
HELD**, not against the class it targets.

> **SHIPPED 2026-08-18 — `TemplateRegistry.applyImpureSubjectVeto`, witness-scoped**, the
> scope this document priced. `ImpureSubjectVetoTests` guards the rule and
> `theShippedVetoMatchesTheScope` pins the shipped population to the one priced here, so
> the two cannot drift into describing different vetoes. It suppresses **8** on this
> corpus and each withheld row renders its reason.
>
> **One thing the measurement did not predict, and it is item 40's finding again.**
> `.refuted` is `FunctionSummary.init`'s **default**, so on a summary nothing analysed it
> means *not computed* rather than *refuted*. The first shipped rule read that default as
> evidence and suppressed **six unrelated suites** whose fixtures build summaries by hand.
> The gate is `bodyFingerprint != nil` — the field's own doc already states the semantics,
> *"`nil` for summaries built without a body … or one of the many hand-built summaries in
> tests"* — and it is a no-op on any scanned corpus, which is why every number below is
> unchanged by it. **A census over a real scan cannot see a defaulted verdict, so it could
> not have caught this; the fast suite did.**

**Measured: neither scope removes a single law that found a counterexample.** The naive
veto removes **10** laws that ran and passed; scoping it to witness-bearing refutations
removes **2**. The 8 spared are all `encode(to:)` under `codable-round-trip` — the one
template measured at 100% yield.

---

## Two paths around the veto (2026-11-12)

**Found** tracing why a generated totality law over SwiftLintRuleStudio's `NSWorkspace.shared.open(url)`
wrapper ran about 4,500 times in #684's measurement. That subject was missed by SEI (no `NSWorkspace`
marker), not by this veto. But tracing the veto showed it runs only inside `TemplateRegistry.discover`,
and two paths reach a stub writer after it:

- **TestLifter's promoted rows** join in `combineAndFilter`. Their evidence sits at the test assertion
  they were lifted from, or at `<corpus>`, so a location-keyed veto could not match them even if it ran.
  `applyImpureSubjectVetoByCallee` matches the callee by bare name, as TestLifter's own recovery does,
  and vetoes only when **every** production function of that name is impure with a witness, so a pure
  namesake leaves the row alone.
- **The `--seeds` fallbacks** (`synthesizeGenericLaws`, `synthesizeMutatorLaws`) write a law for a
  seeded function no template covers. The veto made an impure subject *uncovered*, so it earned
  `f(x) == f(x)`, a stub calling the impurity twice per trial. `ImpureSeedGate` (now `SeedGate`) withholds those laws
  with a note. An `async` function carrying `@ClockDeterministic` keeps its law: SEI refutes every
  `async` declaration on its signature, which is no witness, and the clock claim is what admits it.

Both reuse `isImpureWithWitness`, the predicate this document priced, extracted rather than restated.

**Measured** with `discover --include-possible`, plain and with each repository's seed manifest, by
`main` (`7e4d8e5e`) and the branch, over every seeded source target of the 19 pinned trees (#684's
pins, SwiftFormatRuleStudio at `61cfea1`): 87 targets, 348 runs, every one exit 0.

| path | rows removed | rows added | real impurity | name-token refutation |
|---|---|---|---|---|
| lifted, plain run | 3 | 0 | 3 | 0 |
| determinism fallback, seeded run | 13 | 2 | 3 | 10 |
| mutator fallback, seeded run | 0 | 0 | | |

**Every moved row was checked by hand against its witness:**
- **The 3 lifted rows are real:** two Strong `differential-equivalence` rows over SwiftAssist's
  `loadConfig` (it reads `Data(contentsOf:)`) and the advisory chain into SwiftUMLStudio's
  `matchGlobs` (`FileManager`).
- **3 withheld determinism laws are real:** SwiftAssist's `execute` and SwiftUMLStudio's
  `extractModuleEdges(from:configuration:)` read files; `inferredTypename` sends a SourceKit request.
- **10 rest on `ReducerPurityAnalyzer`'s name tokens, not on an impurity:** SEI's own `combine` and
  `nameGatedInference` name its lattice type `Effect`, and `inferEffects` inherits that through the
  package join; SwiftUMLStudio's five `extract`s call `ParsingStack.run { … }`; pbt-book's `isKilled`
  calls `generator.run(using:)`, and `mutationScore` inherits it. The template veto already
  suppresses every template law over these subjects on the same evidence, which is why only the
  fallback was left. **The defect is the analyzer's tokens, and fixing it restores both.**
- **The 2 added rows are pure namesakes** (SwiftAssist's other `execute(call:context:)`,
  `extractModuleEdges(forPackage:configuration:)`): under `main` the impure same-file twin took the
  seed's `(file, symbol)` key first.

**What it costs, in refutable laws: nothing.** Determinism is the advisory floor, tautological on pure
code, and every lifted row removed sits over a real file read. What the 10 lose is a law that could
only ever fail by executing the impurity the analyzer believes is there.

**Not answered:** the census apparatus (`theShippedVetoMatchesTheScope`, the measured suites) still
counts only the template path; this section's figures come from a one-off A/B, not from a pinned
suite. The lifted path keys on a bare name, which this document's own *Provenance* warns against at
an exact join; unanimity makes it refuse rather than guess, and every lifted row it moved here was a
true impurity, but it was measured on one corpus.

## "False positive" had to be defined before it could be counted

A veto's cost is the good laws it removes. But **`measured-bothPass` does not mean the
property holds** — CLAUDE.md says so outright: it means *no counterexample in the
generated domain*. For an impure subject that is exactly the ambiguous case. A `predicate`
law over `isDirectory(_:)` can pass because the filesystem cooperated, and counting that
pass as a good law would assume the answer this census exists to test.

So a removal is priced four ways, and only the first is an unambiguous loss:

| bucket | recorded outcome | what removing it costs |
|---|---|---|
| **`refuted`** | `measured-defaultFails` | **a law that found a counterexample** — real work, clearly lost |
| `passed` | `measured-bothPass` | it ran and did not refute — **ambiguous**, and suspect exactly where the subject is impure |
| `inert` | `architectural-coverage-pending` / `measured-error` | nothing measurable — it never ran |
| `unrecorded` | *(absent)* | not in the answer key; **priced by nothing** |

---

## Provenance

| | |
|---|---|
| corpus | this repo's `Sources/` — the only corpus with a recorded survey |
| answer key | `fixtures/whole-corpus-survey/2026-08-05-whole-corpus.jsonl`, 281 rows, 139 executed |
| key's subject | `SwiftInferProperties@1ef7128`, 2026-08-05 — **13 days older than this run** |
| join | `SuggestionIdentity.display`, which *is* the survey's `identityHash` |
| scope rule | `PackagePurityJoin.refutingNames`, reused rather than restated |
| harness | `Tests/SwiftInferCoreTests/PurityVetoPrecisionMeasuredTests.swift` (+`Support`) |

**The join is exact, not name-keyed.** Name-keying has been the dominant defect at this
seam in three measurements, and `isDirectory(_:)` alone has two declarations here.

**And the join survived a signature change, which is worth recording.** `isStale` gained a
`diagnostic:` parameter since 2026-08-05 — the survey row reads
`isStale(indexPath:packageRoot:)` and the current declaration is
`isStale(indexPath:packageRoot:diagnostic:)` — and the identity still matched. That is
what a stable cross-run identity is *for*, and it is the property
`fixtures/verify-runs/README.md` exists to defend. Every match is same-template and
same-base-name; no cross-function matches occurred.

**The scope predicate is the shipped one.** `witness-bearing` here means what
`PackagePurityJoin` means by it — a `.refuted` declaration that does not throw, or one
whose body reaches a settled-impure name — because a census scoring a veto against a
*restatement* of its rule would be scoring the restatement.

---

## Re-taken 2026-09-17 — the broad arm re-prices, the scoped arm is blind

**Why.** The control went red: #494 put the full signature into every suggestion identity, which
rehashed `input-totality`, so two removals the 2026-08-05 key had priced read `unrecorded` — 11 of
23, one short of half. This file's own *What would reverse this* names that case: *"the survey is
due a re-take rather than a citation"*. It was re-taken, not relaxed:
`fixtures/whole-corpus-survey/2026-09-17-whole-corpus.jsonl`, 633 rows, on `cbdee60b`.

**840 suggestions · 625 with a survey row · 23 resting on a refuted subject.**

| veto scope | removed | **`refuted`** | `passed` | `inert` | `unrecorded` |
|---|---|---|---|---|---|
| on `.refuted` outright | **23** | **0** | **11** | 2 | 10 |
| scoped to witness-bearing | **10** | **0** | **0** | 0 | **10** |

**The broad arm re-prices and its verdict holds:** 13 of 23 priced, zero refutations, 11 passing
laws — all `codable-round-trip :: encode(to:)`, the same template the 08-18 reading named. A veto on
`.refuted` outright still costs passes that scoping spares.

⚠ **The scoped arm prices NOTHING, and no re-take can fix it.** All ten of its removals are absent
from the index — checked directly, zero entries — because the witness-scoped veto SHIPPED on
2026-08-18 (`applyImpureSubjectVeto`) and removes exactly these suggestions before the index is
built. **The veto removes its own evidence**, so every survey taken after it ships is blind to the
arm that prices it.

⚠ **So three of the suite's seven tests passed on a zero that means *priced nothing***:
`narrowingTheScopeCostsLess`, `noVetoScopeRemovesARefutingLaw` for the narrow arm, and
`scopingSparesThePasses`, whose *broad 11 > narrow 0* reads as "scoping spares 11" and is an
unpriced arm. The control that guards *mostly priced* covered only the broad arm, which is how this
went vacuous without anything turning red. `theShippedVetoMatchesTheScope` is structural and
unaffected.

### Resolved 2026-09-18 (#514) — by the COMPLEMENT, not by either proposed option

⚠ **The issue's first option is REFUTED by measuring it.** *Price the scoped arm against the
pre-veto 2026-08-05 key* was proposed on the reasoning that its witness-bearing rows are
`predicate` and friends, which #494's rehash did not touch. Measured, that key prices the scoped
arm at **3 of 10** — `isDirectory` (passed), `isStale` (passed), `fileExists` (inert), and seven
`unrecorded` — which is below the *mostly priced* bar the same issue proposes adding, so option 1
fails its own control. It does reproduce the broad arm's published **11 of 23** to the digit, which
is what says the instrument is sound and the population is simply gone.

✅ **What the arm is replaced by is the COMPLEMENT, which is fully priced.** The rows scoping
*spares* are the non-witness-bearing removals — precisely the ones the veto does NOT suppress, so
they reach the index and carry outcomes. Scoping's value is a fact about them:

| arm | rows | `refuted` | `passed` | `inert` | `unrecorded` |
|---|---:|---:|---:|---:|---:|
| broad (`.refuted` outright) | 23 | 0 | 11 | 2 | 10 |
| witness-scoped | 10 | — | — | — | **10, unpriceable** |
| **SPARED by scoping** | **13** | **0** | **11** | **2** | **0** |

**The broad arm's ten `unrecorded` ARE the scoped arm**, which is why *13 of 23 priced* was always
a muddy figure: it is 13 of 13 on the half that can be priced, and 0 of 10 on the half that cannot.

**`scopingSparesThePasses` now counts the spared rows directly rather than as `broad − narrow`.**
The subtraction gave the same 11 and gave it for the wrong reason — the narrow term is a zero
meaning *priced nothing*, so the assertion reduced to `broad > 0` and would have read 11 as
*scoping spares 11* even had scoping spared nothing. `narrowingTheScopeCostsLess` keeps only what
is structural (the two scopes partition the removals); its cost comparisons could not fail.

✅ **`theScopedArmIsUnpriceable` is the second control, and it guards the mechanism**: every scoped
removal must be absent from the survey. It goes RED exactly when the veto stops suppressing them —
which is the moment re-pricing becomes possible — and it was confirmed red against the pre-veto key,
naming those same three rows. The failure this suite ran into was silence, so the mechanism is now
asserted rather than footnoted.

**What stands:** the 2026-08-18 scoped verdict below — *0 refutations, 2 passes, both intended* —
as a **dated** result, taken on the last survey before the veto shipped. **What is still lost:** the
ability to re-derive it. *A control must cover every arm a census quotes* is the general lesson.

---

## The measurement (2026-08-18)

**712 suggestions · 274 with a survey row · 20 resting on a refuted subject.**

| veto scope | removed | **`refuted`** | `passed` | `inert` | `unrecorded` |
|---|---|---|---|---|---|
| on `.refuted` outright | **20** | **0** | **10** | 3 | 7 |
| scoped to witness-bearing | **8** | **0** | **2** | 2 | 4 |

### The headline is the zero

**Neither scope removes a law that found a counterexample.** The unambiguous loss — a law
that did refuting work and would be suppressed — is **zero at both scopes**. Whatever else
a veto costs here, it does not cost a refutation.

### The scoping recommendation is now priced, and it holds

The refactoring-reach census recommended scoping to witness-bearing refutations rather
than vetoing on `.refuted` outright. That was an argument; it is now a number. **Scoping
spares 8 passing laws, and all 8 are `encode(to:)` under `codable-round-trip`** — refuted
only by `propagatedTry`, which is the analyzer failing to see past a `try` rather than
evidence of an impurity. `encode(to:)` throws because the `Encoder` API throws.

**Item 32's arithmetic a fifth time**: the broad tally is 20 and the actionable scope is 8,
so a veto sized from the raw population would over-report its own reach by 2.5×.

### The two passing laws the scoped veto still removes

`predicate :: isDirectory(_:)` and `predicate :: isStale(...)` — both `measured-bothPass`,
both reading the filesystem. **These are the cases the veto exists for, not the cases it
gets wrong.** A `predicate` law whose subject stats a path passes when the path happens to
be there; the pass is a fact about the machine, not about the function. Removing them is
the intended effect and should not be counted as a cost.

That leaves the scoped veto with a measured cost of **zero refutations and two passes it
should arguably be removing anyway** — which is as close to free as this apparatus can
show.

---

## The control fired, and was corrected rather than relaxed

**Its first version asserted that half of all 712 suggestions carry a survey row. 274 do,
so it failed.** The gap is not drift: the survey's own README says **"281 records, one per
**index** entry"** — a filtered population that was never a map of every suggestion. The
assertion compared a *discover* population against an *index* one and would have failed at
any corpus size and any staleness.

What the control guards is one threat — **a join that resolves nothing reports a veto that
costs nothing** — and the quantity that threat turns on is what fraction of the *removals*
are priced. That is **13 of 20**, and the control now asserts it.

**Recorded because the distinction is the whole difference between correcting an
instrument and fitting it to its result.** A threshold moved because the number came out
wrong is the second thing; a predicate replaced because it compared the wrong two
populations is the first.

---

## What this does NOT establish

**Anything about the 7 unrecorded removals**, four of them in the scoped population.
They are absent from the index the survey was taken over, so nothing here prices them.
The honest ceiling on the scoped veto's cost is therefore *2 passes plus up to 4 unknowns*.

**Anything about another corpus.** OrderedCollections and SwiftPropertyLaws have no
recorded survey, so their removals — including the 6 the one-hop join added — are unpriced.

**That the 2 passing laws are wrong.** They ran and did not refute. The argument that a
filesystem predicate's pass is untrustworthy is a *reading* of that outcome, and it is
stated as one.

**That a veto should ship.** This prices one; it does not decide it. What it removes from
the decision is the objection that the cost is unknown.

---

## The verdict

**A witness-scoped veto is affordable on this corpus**: 0 refutations, 2 passes both of
which are the intended target, 4 unpriced.

**A veto on `.refuted` outright is not the same thing and should not be shipped as though
it were**: 10 passing laws, 8 of them under the only template with 100% yield, all
suppressed for a refutation that is the analyzer reporting its own blindness.

## What would reverse this

- **A removal lands in `refuted`.** Pinned by `noVetoScopeRemovesARefutingLaw`; it is the
  only unambiguous loss and it is currently zero at both scopes.
- **Scoping stops sparing anything.** Pinned by `scopingSparesThePasses` — the
  recommendation rests entirely on that gap.
- **The removals stop being mostly priced.** Pinned by the control. At that point the
  survey is due a re-take rather than a citation.
