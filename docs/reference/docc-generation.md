# Verified-only DocC generation (`swift-infer docc`, V1.142)

> **Status:** `reference` · **As of:** 2027-01-01

Emits DocC documentation for the properties in `.swiftinfer/index.json`, gated
to the **verified** subset: a row is documented only when it has a
`measured-bothPass` record in `.swiftinfer/verify-evidence.json` (joined by
identity hash, `0x`-stripped), the code it was measured on hasn't changed since,
and, for an interaction invariant, the run tried every action.

**Run `verify` again before `docc`.** `docc` compares the code of the function that
was tested, not of the functions it calls. If one of those has changed, the page
still promises the law, even when it is no longer true. Each page says so.

## Why verified-only

Published documentation is trusted as authoritative, so it must be **provable**,
not inferred. A `.likely` / `.possible` property is a reviewed *guess*; putting
it in DocC makes a guess read as a guarantee — worse than silence. So the
generator documents exactly the subset the measured-verify pipeline confirmed,
and nothing weaker. (Inferred-but-unverified rows remain visible through
`swift-infer query` / `discover`, which are understood as candidate surfaces.)

Seven consequences of that principle, baked in:
- **A partial pass is left out.** An interaction run can pass without trying
  every action in full. The verifier can't build some payloads, and builds others
  in one fixed form: a `Result<_, any Error>` is only ever sent as `.failure`, a
  `PresentationAction` as `.dismiss`, an `IdentifiedActionOf` as one element, and
  a `BindingAction` with one value per field. Outside TCA it sends what
  `allCases` lists, so an `Action` with a payload counts too. It is recorded
  as `measured-bothPass` with `excludedActionCount` above 0. The generated
  sentences are unconditional ("at most one is active at a time"), and an action
  nobody tried may be the one that breaks them. An interaction record with no
  count at all is left out for the same reason. Algebraic laws have no actions,
  so a missing count means nothing there.
- **A pass on code that has changed is left out.** `docc` checks each pass by the
  rule `discover` uses (`VerifyEvidenceScoring.stalenessCaveat`): the fingerprint
  recorded with the evidence must match the code now. It scans the source itself,
  read-only, because the index's own fingerprints are only as new as the last
  `swift-infer index`, and the index keeps rows for laws that are gone. An
  algebraic law is compared by the bodies it names, so an edit elsewhere in the
  file doesn't withdraw it. That is right for an unrelated edit, but **an edit in a
  function that the tested one calls isn't noticed**: with `normalize` calling
  `folded`, change what `folded` returns, and `docc` still publishes the old pass of
  `normalize`. Only one such change is noticed: a called free function that became
  impure, below. So run `verify` again first. If the law is now broken, `docc` leaves
  it out. An interaction invariant is compared by the whole file its reducer or view model is
  declared in, so any edit there does. **An edit in another file doesn't**: change an
  action in an `extension` kept in its own file, or a function there that the reducer
  calls, and `docc` still publishes the old pass. Re-run `verify-interaction` after
  such an edit. A record with no fingerprint (from an old version) can't be matched, and
  is left out; re-run `verify` or `verify-interaction`.
- **The source and the evidence are one package's.** That is the package in
  `--directory`, else the one `--index-path` points into, else the current
  directory's. `--evidence-path` overrides where the evidence is read. The index
  records absolute paths; in a copied package `docc` reads the copy, not the original.
- **The law is looked up in the file the index recorded.** While that file or its target still
  declares the function, a copy in another target doesn't count. If it is gone, one that moved to
  another file the package builds does; an old copy in `Tests` or `Examples` doesn't. The manifest
  says which files each target builds. If one of several overloads moves, re-run `index`.
- **A function that became impure loses its law.** So does one that directly calls a free function
  that did, judged by what its own target can call. These are missed: a method call, a function in
  another package (one in `Packages/` too), one in a target outside `Sources` that is used without
  being declared as a dependency, and one whose name another dependency has for a pure function.
- **Jargon → behavior.** `monoid` / `semilattice` labels are translated to the
  consequence a caller cares about ("argument order doesn't change the result"),
  not the algebra term.
- **No cross-type / refactor insights in DocC.** "You have three monoids,
  consider unifying them" is author-facing design feedback, not reader
  documentation — it stays in the tool's output, out of the published docs.

## CLI

```
swift-infer docc [--directory <root>] [--index-path <p>] [--evidence-path <p>]
                 [--output <dir>] [--dry-run]
```

- Reads the index + verify-evidence, groups verified properties by containing
  type, and writes one DocC **symbol-extension** `.md` per type
  (`# ``Type`` ` + `@DocumentationExtension(mergeBehavior: append)`) plus a
  single `VerifiedProperties.md` **article** for top-level functions. A view
  model's invariants go on the view model's page.
- **Non-invasive default:** writes to `<root>/.swiftinfer/docc/` (tool-owned),
  never the source tree. Point `--output` at a real `<Target>.docc/Extensions/`
  directory to feed the pages straight into a DocC catalog.
- `--dry-run` lists the pages without writing.
- Whatever is left out is listed on stdout with the reason: the actions a partial
  pass never tried, or why a pass can't be matched to the current code. If a page from an
  earlier run would no longer be written, whether its law was refuted, went stale or moved to
  another page, a warning names it; `docc` never deletes files. It names a page only when it has
  evidence about every law on it, so nothing is named when the evidence file is missing. Laws
  are matched by their text: a page worded for an older index can be missed, and in a folder
  two packages share, a page of the other's is named only if it says exactly the same thing.
- No verified evidence → nothing is written (with a hint to run
  `swift-infer verify --all-from-index` first).

## Example output

A reducer with a verified `.dismiss` idempotence invariant yields
`.swiftinfer/docc/NavFeature.md`:

```markdown
# ``NavFeature``

@Metadata {
    @DocumentationExtension(mergeBehavior: append)
}

## Verified Properties

Behavioral properties SwiftInfer verified by executed property tests.

- **Idempotent action** — Dispatching the action twice leaves state as if it were dispatched once. `.dismiss`

- Note: Generated by `swift-infer docc` from measured verify evidence — every
  property here is backed by a passing property test. A later change in a function
  that the tested one calls isn't noticed, so run `swift-infer verify` or
  `verify-interaction` again before you regenerate; do not edit by hand.
```

## Deliberate omissions

- **Name-redundancy suppression** (skipping a note the symbol name already
  implies, e.g. idempotence on `normalize`) is *not* implemented. For the
  verified subset it's low-value — the note is provably true either way — and
  the heuristic risks suppressing genuine information; left as a possible future
  refinement, not a correctness gap.
- **Source-injected `///` comments** are not written; the non-invasive
  extension-file model is preferred (the tool never mutates source, per §16).

## Files / tests

- `DoccPageBuilder.swift` (pure: gate, jargon mapping, grouping, render, write),
  `SwiftInferCommand.Docc.swift` (the subcommand),
  `VerifyEvidenceLog+PartialPasses.swift` (complete or partial, shared with
  `report`), `CurrentFingerprints.swift` (the read-only scan).
- `DoccStaleEvidenceTests` (edits, renames and unfingerprinted records, driven
  through the command), `DoccSourceRootTests` (which package, target and copy the source is
  read from), `DoccStalePagesTests` (which old pages it says to delete), `DoccPageBuilderTests` (verified gate, both-surface mapping, grouping,
  render, file write), `PartialPassConsumerTests` (partial passes, here and in
  `report`, `prove-then-show` and `accept-check-interaction`).
