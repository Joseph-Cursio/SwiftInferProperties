# Prove-then-show (`swift-infer prove-then-show`, V1.144)

> **Status:** `reference` · **As of:** 2027-01-01


The one-shot **inversion of the conservative default**. Normally `discover`
*hides* `Possible`-tier picks to avoid overwhelming you with false positives.
`prove-then-show` instead **tests** every pick it can (including `Possible`) and shows
what survives — because execution, not a static score, is the arbiter of truth.

## What it does

Three steps in one command:

1. **Index** the target *with* `Possible`-tier picks included (the whole point
   is to test the low-confidence ones the default view hides).
2. **Prove** — run the measured verify survey over every pick of the target
   (`verify --all-from-index` internally, quietly). The index also keeps the picks
   of targets indexed before, and those are left out.
3. **Show** — classify the live results into five honest buckets.

A `--target` that isn't there is an error, which names the targets there are and exits
with 64, as for `discover` and `index`.

```
swift-infer prove-then-show --target <T> --corpus-module <T>
            [--surface algebraic|interaction] [--max-parallel N]
            [--budget small|medium|large] [--template <name>] [--family <name>]
```

`--corpus-module` is required: the verifier builds against the target's
compiled module to construct carrier values.

**Two surfaces (V1.148).** `--surface algebraic` (default) rides
`verify --all-from-index` over the algebraic picks. `--surface interaction`
rides `verify-interaction --all` over the reducer / MVVM invariant families
(`--family` restricts to one), classifying the same buckets — so a
`.possible` interaction invariant that *passed* execution surfaces, one that
*failed* is dropped, and a reducer that couldn't be constructed lands in
Unverifiable. A view model is run by its own survey
(`ViewModelVerifyInteractionSurvey`), and each survey records evidence only for
the carriers it can run. Each count, flag and selection of a view model gets its own
check. A count is checked against the list it names (`trackCount` against `tracks`),
or against the only list there is; otherwise it is Unverifiable. An invariant neither can check (idempotence on a view
model, output calls of a VIPER / MVP role) is Unverifiable, with the reason on
its row. A shared row-based renderer serves both; the algebraic and
interaction surveys already speak the same 5-outcome vocabulary.

## The five buckets

| Bucket | Meaning | Action |
|---|---|---|
| **Proven** | `measured-bothPass` — held under an executed property test | **surface these** |
| **Expected to hold** | `measured-defaultFails` on a `.likely`-or-better pick, with a counterexample and no partial coverage. On the interaction surface the invariant check itself must have failed: a trap in the subject's own code stays in Disproven | **read these first** — and read both readings |
| **Disproven** | `measured-defaultFails` on a lower-confidence pick, or on a stronger one that misses a condition above; its row says which | a guess that did not survive |
| **Unverifiable** | `architectural-coverage-pending` — no generator for the carrier, or another reason that its heading gives | **NOT tested, NOT a pass** — explicitly separated |
| **Inconclusive** | edge-case advisory / tooling error | needs a look |

**The first line counts the picks that were tested**, out of all: `3 of 5 pick(s) tested`. A
pick was tested when its run gave an answer. An Unverifiable one wasn't, and neither was one that
is Inconclusive because of an error, such as a build that failed or a run that crashed.

**A pair of functions from two types is left out on purpose**, and is Unverifiable. Every version of
a codec is paired with every other, and few of those pairs were meant to fit together. Test one that
was with `verify --suggestion <hash>`. The pair is tested here too if the types' names say that they
belong together, as `FlagWriter` and `FlagReader` do, or if both functions have the same
`@Discoverable(group:)`.

**A partial pass says so.** On the interaction surface a run can pass without trying every
action, because the verifier can't build some payloads. The row stays in Proven and names what
was left out, and the tally counts it:

```
  Proven 2 (1 partial) · Expected-to-hold 0 · Disproven 0 · Unverifiable 0 · Inconclusive 0

PROVEN — surface these (verified by an executed property test)
  ✓ cardinality  Router.body   (partial exploration: explored 2 of 3 action types (excluded: child))
  ✓ idempotence  NavFeature.reduce
```

An action sent in one fixed form only is named too: `partly tried: loaded (only .failure)` means
the run never sent `.loaded(.success(_))`. Outside TCA the run sends what `allCases` lists, and an
`Action` with payloads has to write that list by hand, so its payload cases read `(only the forms in
allCases)`, even when the list happens to be complete.

Read such a row as "no counterexample among the actions it tried". `swift-infer docc` doesn't
publish it.

**Expected to hold is a VISIBILITY class, not a verdict about your code**, and the
distinction is measured rather than cautious. `docs/plans/suspected-defect-verdict-scope.md`
§11 scored every signal that might separate *"the guess was wrong"* from *"the code is
wrong"*: the conjecture caveat fires on **14 of 14** refutations on record, defects and
false laws alike, and a body-shape reader would suppress the real defects while keeping the
false law. The distinguishing question is whether the property was ever *intended* to hold,
which is not in the code.

So the section renders **both readings and picks neither**. `fixtures/planted-defect-arm`
holds the measured pair that forces this: at the same tier, in one run, `BlendSummary`'s
`associativity` refutation is a real defect and `PathSegment`'s `commutativity` refutation
is a false law about correct code. Any wording that fits one misdescribes the other.

Tiers come from the index built in step 1, so they are **pre-verify**. When no tier is
available every refutation stays in Disproven — a missing tier must never promote a row
into a section headed *read these first*.

The **Unverifiable** bucket is the honest core of the design: an
un-constructible carrier (see the "non-constructible carrier" notes) can't be
tested, and that must never be mistaken for a clean pass. This distinction only
exists in the *live* survey records — when persisted to `verify-evidence.json`,
`architectural-coverage-pending` collapses to `measured-error` — so the command
runs over the survey results, not the saved evidence.

## Example (the loop working)

A `CaseIterable` enum `Level` with a genuinely-commutative `join` (max) and a
falsely-"commutative" left-biased `combine`:

```
$ swift-infer prove-then-show --target LoopDemo --corpus-module LoopDemo --template commutativity

Prove-then-show — 2 of 2 pick(s) tested

  Proven 1 · Expected-to-hold 0 · Disproven 1 · Unverifiable 0 · Inconclusive 0

PROVEN — surface these (verified by an executed property test)
  ✓ Level  commutativity  join(_:_:)

DISPROVEN — a low-confidence guess that execution refuted, or a stronger one for the reason on its row
  ✗ Level  commutativity  combine(_:_:)   [counterexample: (medium, low)]
```

`join` was hidden at `Possible` by the static default; execution promoted it.
`combine` was shown at `Likely` (the verb "combine" scored +40); execution
disproved it. The command corrects both.

## Bounded by constructibility

On a package whose types aren't in the strategist's generator recipe set (e.g.
`attaswift/BigInt` — `BigUInt`/`BigInt` are neither `CaseIterable` nor
synthesizable memberwise structs), **every** pick lands in Unverifiable
(`unsupported-carrier`), and the command says so plainly rather than implying a
pass. Widening carrier coverage is what moves picks out of that bucket.

## Retaining a run so the next one can be diffed against it

`--retain-run <path>` writes this run's per-pick records, plus provenance, to a JSON file;
`--retain-label` names the arm. `swift-infer survey-diff --before X --after Y` then compares
two of them **row by row**.

```
swift-infer prove-then-show --target SwiftInferCore --budget small --max-parallel 4 \
    --retain-run fixtures/verify-runs/2026-08-14-SwiftInferCore.json \
    --retain-label "SwiftInferCore @ c998752 (kit 3.28.0)"
```

**A run from before #881 can hold rows of other targets**, indexed earlier in the same tree. In a
diff they show up as gone.

**Write it somewhere committed.** `.swiftinfer/` is gitignored and swept by `make clean-temp`
by design, and that is how the four earlier surveys of this repo were lost — see
`fixtures/verify-runs/README.md`, which carries the full argument and the re-run traps.

Two things the diff does that a bucket count cannot. A change of decline **cause** inside one
bucket is reported as loudly as a change of bucket, because the best result of the most recent
pass was two rows whose bucket held and whose cause moved. And a verdict change is split by
whether `subjectFingerprint` moved — *the body changed too* is ordinary, *the body is
byte-identical* means the tool changed or the run is not deterministic.

Retaining is **best-effort**: a write failure warns on stderr and never fails the command, since
the report on stdout is the primary output and a 12-minute survey should not die at the last
step over a directory permission.

## Files / tests

- `RetainedSurveyRun.swift` (the artifact), `SurveyRunDiff.swift` (the comparison),
  `SurveyRunDiffRenderer.swift`, `SwiftInferCommand.SurveyDiff.swift`. Tests:
  `SurveyRunDiffTests` (13) — the load-bearing arm is the cause-only one.
- `ProveThenShowRenderer.swift` (pure classifier/renderer),
  `SwiftInferCommand.ProveThenShow.swift` (the subcommand). The survey entry
  (`Verify.runAllFromIndex`) gained a `quiet` flag + a `[SurveyRecord]` return
  so the command can render its own summary; `persistSurveyBatch` split to
  `SwiftInferCommand.Verify+AllFromIndex+Persist.swift` for the file-length cap.
- `ProveThenShowInteractionSurvey.swift` joins the reducer and view-model surveys
  into rows.
- Tests: `ProveThenShowRendererTests` (5), `ProveThenShowInteractionRenderTests`,
  `ProveThenShowInteractionEvidenceTests` (from a run to the rows),
  `PartialPassConsumerTests` (partial rows). Verified end-to-end on the `Level`
  corpus (Proven + Disproven live) and on BigInt (all Unverifiable).
