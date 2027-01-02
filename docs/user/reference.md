# Reference

> **Status:** `reference` · **As of:** 2026-07-30


Lookup-style documentation for the SwiftInferProperties tool. Every CLI flag, every template, every file schema. For task-oriented walkthroughs, see the [user guide](guide.md). For the design rationale behind any particular threshold or weight, follow the PRD §-references in the relevant section.

> **Tracks v1.4.** All flag tables and schemas reflect the v1.4 surface unless explicitly marked.

## Contents

- [Command-line interface](#command-line-interface)
  - [`discover`](#discover)
  - [`drift`](#drift)
  - [`convert-counterexample`](#convert-counterexample)
  - [`metrics`](#metrics)
  - [`scaffold`](#scaffold)
  - [`scaffold-kit-suites`](#scaffold-kit-suites)
  - [`index`](#index)
  - [`query`](#query)
  - [`docc`](#docc)
  - [`insights`](#insights)
  - [`prove-then-show`](#prove-then-show)
  - [`survey-diff`](#survey-diff)
  - [`corpus`](#corpus)
  - [`census`](#census)
  - [`known-properties`](#known-properties)
  - [`report`](#report)
  - [`suggest-refactors`](#suggest-refactors)
  - [`verify`](#verify)
  - [`accept-check`](#accept-check)
  - [`discover-reducers`](#discover-reducers)
  - [`verify-value-semantics`](#verify-value-semantics)
  - [`verify-interaction`](#verify-interaction)
  - [`discover-interaction`](#discover-interaction)
  - [`drift-interaction`](#drift-interaction)
  - [`accept-interaction`](#accept-interaction)
  - [`accept-check-interaction`](#accept-check-interaction)
  - [`metrics-interaction`](#metrics-interaction)
  - [`accept-bridge`](#accept-bridge)
  - [Exit codes](#exit-codes)
- [Templates](#templates)
- [TestLifter detectors](#testlifter-detectors)
- [Inferred preconditions](#inferred-preconditions)
- [Inferred domains](#inferred-domains)
- [Equivalence-class hints](#equivalence-class-hints)
- [Signals and scoring](#signals-and-scoring)
- [Tier definitions](#tier-definitions)
- [Vetoes](#vetoes)
- [RefactorBridge protocol clusters](#refactorbridge-protocol-clusters)
- [File schemas](#file-schemas)
  - [`decisions.json`](#decisionsjson)
  - [`baseline.json`](#baselinejson)
  - [`vocabulary.json`](#vocabularyjson)
  - [`config.toml`](#configtoml)
- [Generated output layout](#generated-output-layout)
- [Skip annotation syntax](#skip-annotation-syntax)
- [Suggestion identity hashes](#suggestion-identity-hashes)
- [Discover output format](#discover-output-format)

---

## Command-line interface

`swift-infer` exposes 28 subcommands, `discover` being the default. Run any subcommand with `--help` to see locally rendered usage; the entries below mirror that output, and every flag table has the same two columns. Types are visible in each flag's own value placeholder, and defaults are stated in the description where they matter, which is how `--help` reports both.

### `discover`

Scan a target for inferred property candidates. Read-only by default; `--interactive` and `--update-baseline` are the only flags that write to disk.

| Flag | Description |
|---|---|
| `--target <name>` | **Required.** SwiftPM target name. Resolved to `Sources/<target>/` relative to the working directory. |
| `--include-possible` / `--no-include-possible` | Show Possible-tier suggestions (score 20–39). Hidden by default per PRD §4.2. |
| `--vocabulary <path>` | Vocabulary file. When omitted, falls back to `[discover].vocabularyPath` in `config.toml`, then to `<package-root>/.swiftinfer/vocabulary.json`. |
| `--config <path>` | Config file. When omitted, walks up from `--target` directory to `<package-root>/.swiftinfer/config.toml`. |
| `--test-dir <path>` | Directory the TestLifter pass scans; defaults to `<package-root>/Tests/`. Missing path warns on stderr and falls back to walk-up resolver. |
| `--stats-only` | Render per-template / per-tier counts instead of full explainability blocks. |
| `--docstring-advice` / `--no-docstring-advice` | Append a "Reference definitions from docstrings" advisory block: for a documented function whose doc states a checkable contract, it pairs that sentence with the law it defines. **On by default** (measured without `--seeds`: 8 of 10 hand-keyed kernels on the SwiftProjectLint road test, against 2 from the templates). Where it offers a runnable reference-oracle scaffold, the call is spelled the way `accept` spells it — a qualified static call, a drawn receiver for a method, `try?` / `await` / the actor hop — and a member's `<name>_reference` is declared in an `extension` of its type; where no scaffold can compile (a `private` subject, a generic one, an `inout` or closure parameter, a result with no `==` — an existential or opaque one included —, a static member of a protocol extension or of a constrained extension of a generic standard-library type, an argument no generator derives), it prints `no runnable reference oracle:` with the reason instead. A printed scaffold is meant to compile once pasted into a test file that `@testable import`s the module and imports Foundation, Testing, PropertyBased and PropertyLawKit (plus any module the subject's own file imports for a type its signature names), and its one `fatalError` line is replaced. Known exceptions, each shared with `accept`'s determinism stub: a Swift-5-language-mode package, where the kit's `Gen.frequency` and `Gen.oneOf` are unavailable; a receiver of a global-actor-isolated type built through its isolated initializer, and a `.defaultIsolation(MainActor)` target; and a parameter whose bare type name the generator resolver matches to a different scanned type of the same name (SwiftPropertyLaws#63). Pasting several scaffolds into one file can declare a comparison helper (`approximatelyEqual`, or `sameNumber`, `sameElements` and the others a result holding floating-point numbers uses) or a `Sendable` shim twice. Under `--seeds`, the documented functions the manifest does not name as functions to analyse — including one only an extractable-kernel seed names — follow in a compact second block, "Documented contracts outside the seed focus" — two lines each, no scaffold — so the focus drops none of the advice. `--no-docstring-advice`, or `[discover].docstringAdvice = false` in `config.toml`, suppresses both. Not rendered under `--stats-only`. Advice never enters accept / verify. |
| `--interactive` | Walk surviving suggestions one at a time with Accept / Skip / Reject / B / B' prompts. Mutually exclusive with `--update-baseline`. |
| `--update-baseline` | Snapshot visible suggestion identities to `<package-root>/.swiftinfer/baseline.json` for `swift-infer drift`. From a scan of several targets, it can hold more than the list shows: see [`drift`](#drift). |
| `--dry-run` | With `--interactive`, suppress writes (file stub + `decisions.json` update) but still print would-be paths. No-op without `--interactive`. |
| `--output-dir <path>` | Directory that receives accepted `--interactive` writeouts — the one holding the `SwiftInfer/` and `SwiftInferRefactors/` trees. When omitted, swift-infer reads `Package.swift` and picks a declared **test target**'s directory. The run always prints the destination and whether anything builds it. |
| `--seeds <path>` | JSON seed manifest (`swiftprojectlint … --format pbt-seeds`). Discovery still scans the whole target, but surfaced suggestions are focused to functions the manifest names — the consumer side of the `lint → infer` pipeline. A seeded pure function no template matched still earns the generic determinism law, and a seeded `pure-mutator` (a pure function that returns nothing and changes one value) earns `mutator-determinism` and the `mutator-idempotence` conjecture (the latter behind `--include-possible`), which `accept` writes over copies of the mutated value — `f(&copy)` or `copy.m()`. A seed's `requires` (the `Equatable` conformances a law waits on) leads the caveats of every law synthesized for it. Focusing is deliberately not total (see `SeedFocus`): docstring advice for a function the manifest does not name as one to analyse is listed in brief in a second block rather than dropped (see `--docstring-advice`). An **empty** manifest does not focus at all, and neither does one holding only extractable-kernel seeds. Missing or malformed file is an error. |

**Walk-up resolution.** The `--vocabulary`, `--config`, and `--test-dir` defaults all walk up from `Sources/<target>/` until they find `Package.swift`, then look for the conventional location relative to the package root.

**Precedence** (most → least specific): CLI flag > `config.toml` > built-in default.

**Output.** `discover` writes to stdout (the rendered suggestion stream) and stderr (warnings: vocabulary load failures, config parse warnings, missing test directory, etc.). A suggestion accepted or rejected in `.swiftinfer/decisions.json` is left out, and a line says how many are; `--update-baseline` still records them all. Stdout is byte-stable as a function of (target sources, vocabulary, config, decisions) per PRD §16 #6.

### `drift`

Diff current discovery output against `<package-root>/.swiftinfer/baseline.json`; emit non-fatal warnings for Strong-tier suggestions that are new, or weren't Strong in the baseline, and lack a recorded decision.

| Flag | Description |
|---|---|
| `--target <name>` | **Required.** Same shape as `discover`. |
| `--baseline <path>` | Explicit baseline file. Default: `<package-root>/.swiftinfer/baseline.json`. |
| `--vocabulary <path>` | Same shape as `discover`. |
| `--config <path>` | Same shape as `discover`. |

**Detection rule.** A suggestion triggers a drift warning iff:

1. Its identity hash is **not** in `baseline.json`, or its `tier` there is below Strong.
2. Its identity hash is **not** in `decisions.json`.
3. It is **Strong** tier (score ≥ 75).

Likely / Possible / Advisory tiers never trigger drift, even when new.

A suggestion that moved up isn't new, so its warning has words of its own: `suggestion 0x… for normalize(_:) at … is now Strong, was Likely`. Updating the baseline, or recording a decision, ends it. The snapshot and `drift` grade alike, by the evidence of `verify` and of PropertyLawKit. A scan of several targets, such as all of `Sources/`, can score a suggestion lower than a scan of its target does, when another target has a type of the same name, so the snapshot takes the better tier. It can also leave a suggestion out that a scan of its target shows, as when the function calls one of another target that writes to a file. The snapshot holds such a suggestion too if it is Strong, though the list doesn't show it, unless `--seeds`, `--packs` or `--require-corroboration` narrowed the run. All this means a scan of each target too, even of an only one, which can take three times as long. If two targets share a suggestion and it is Strong in one of them, `drift` says nothing when it becomes Strong in the other. `drift-interaction` says only "new": its baseline holds no rule below Strong.

**Output.** Warnings to stderr (one line each, prefixed `warning: drift:`). Summary to stdout (`N drift warnings emitted.` or `No drift detected.`). Always exits 0 — drift never fails the build (PRD §3 non-goal). To fail CI on drift, grep stderr for `warning: drift:` and exit non-zero from your CI script.

### `convert-counterexample`

Pin a counterexample input as a regression test. Useful when a generated property test fails and you want the failing input committed as a permanent test case before fixing the underlying bug.

| Flag | Description |
|---|---|
| `--template <name>` | **Required.** Template name. See valid values below. |
| `--callee <name>` | **Required.** Function being tested. |
| `--type <name>` | **Required.** Type of the counterexample value. For `commutativity`, `associativity` and `monotonicity`, whose counterexample is a pair or a triple, the type of **one** value: `--type String --counterexample '("a", "b")'`, not `--type '(String, String)'`. |
| `--counterexample <source>` | **Required.** Swift expression source for the failing input. Quoted as a single argument. |
| `--operand <source>` | Second value, for an idempotence law on a method that takes one: `a.merge(b).merge(b) == a.merge(b)`. `idempotence` only. Give `--callee` with its label, e.g. `'merge(with:)'`. |
| `--reverse-callee <name>` | **Required for round-trip and inverse-pair.** Inverse function. |
| `--identity-element <source>` | **Required for identity-element.** Swift expression for the identity value, such as `IntSet.empty` or `0`, written into the test as it is given. A bare name, such as `empty`, is taken as a member of `--type`. |
| `--seed-source <source>` | **Required for reduce-equivalence.** Swift expression for the reducer's seed value. |
| `--reduce-element-type <name>` | **Required for reduce-equivalence and count-invariance.** Element type of the collection being reduced. |
| `--invariant-keypath <keypath>` | **Required for invariant-preservation.** KeyPath expression naming the preserved invariant. |
| `--package-root <path>` | Override the default walk-up to find `Package.swift`. |

**Valid `--template` values:** `idempotence`, `round-trip`, `monotonicity`, `invariant-preservation`, `commutativity`, `associativity`, `identity-element`, `inverse-pair`, `count-invariance`, `reduce-equivalence`.

**Output.** Writes a self-contained `@Test` function to `<package-root>/Tests/Generated/SwiftInfer/<template>/<callee>_regression_<hash>.swift` where `<hash>` is the first 8 hex characters of `SHA256(--counterexample)`, or of both values when `--operand` is given. Prints the path to stdout. The emitted test makes no values of its own, so it has no generator, trials or seed: it binds the given input to a constant and checks the rule for it with one `#expect`, such as `#expect(decode(encode(value)) == value)`.

Re-running the command with the same `--counterexample` value is idempotent — the file path is a function of the input hash. Different counterexamples for the same callee produce different files.

### `metrics`

Aggregate one or more `decisions.json` files into per-template acceptance / rejection / suppression rates plus a tier-mix breakdown. Closes PRD §17.2's deferred surface (v1.4).

| Flag | Description |
|---|---|
| `--directory <path>` | Override the package-root for default-mode walk-up; defaults to the current directory. Ignored when `--decisions` is passed. |
| `--decisions <path>` | Explicit decisions.json file. Repeatable, for multi-corpus aggregation. |

**Default mode** (no `--decisions`): walk up from `--directory` (or CWD) to find `Package.swift`, then read `<package-root>/.swiftinfer/decisions.json`.

**Aggregation mode** (one or more `--decisions`): read each file, merge via `Decisions.merge(_:)` (most-recent timestamp wins per identity hash), render a single combined table.

**Output.** Combined report to stdout. Warnings (missing files, schema mismatches) to stderr. The tabular layout is fixed and documented in [discover output format](#discover-output-format) below.

**Scope limits (v1.4).** Three of PRD §17.2's five metrics ship; two are deferred to v1.5+:
- Time-to-adoption (requires `surfacedAt: Date` field on `DecisionRecord`)
- Post-acceptance failure rate (requires `firstCommitPasses: Bool?` field + CI hook)

JSON output mode and per-corpus breakdowns are also deferred (table-only, single combined view in v1.4).

### `scaffold`

Emit best-effort gen() stubs (with <#...#> placeholders) for types that can't be fully auto-derived. A type that the tool knows no way to build gets no stub: the output names it, with the reason.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target to scan (Sources/<target>/). |
| `--sources <sources>` | Path to a source directory to scan directly, bypassing the Sources/<target>/ convention. The Xcode escape hatch: an app has no SwiftPM target, so point this at the folder your .swift files live in. Mutually exclusive with --target; pass exactly one. |
| `--test-dir <test-dir>` | Override the test directory TestLifter scans. |
| `--output <output>` | Output path for the scaffold file. Defaults to Tests/Generated/SwiftInfer/Scaffolds.generated.swift. |

### `scaffold-kit-suites`

Emit the PropertyLawKit conformance-law tests your types already owe.

A `Codable` test fails when a value isn't the same after it is saved as JSON and loaded again. For a type that drops a property on purpose, a comment in the test says how to relax it: name the properties it keeps, or delete the `options` argument to be warned only. A test written by an earlier version only warns: add that argument, or run the command again.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target to scan (Sources/<target>/). |
| `--sources <sources>` | Path to a source directory to scan directly, bypassing the Sources/<target>/ convention. The Xcode escape hatch. Mutually exclusive with --target; pass exactly one. |
| `--module <module>` | Module name for the emitted `@testable import`. Defaults to --target's value; required when scanning with --sources, since a directory does not name a module. |
| `--output <output>` | Write to this path instead of stdout. |

### `index`

Build or update the SemanticIndex at `.swiftinfer/index.json` (PRD §20.1). Joins discover output with the recorded decisions. Index one target at a time: each run updates the rows of its own target, so a law that two targets each state has a row for each. A row that a later run doesn't find is kept as history unless you pass `--fresh`.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target to scan. Resolved to Sources/<target>/ relative to the working directory. |
| `--seeds <seeds>` | Path to a `.pbt/seeds.json`. Filters the index to what the seeds point at — the same focusing `discover --seeds` applies — and writes `.swiftinfer/seed-index.json`, NEVER the conventional index. Consume it with `verify --all-from-index --index-path`. |
| `--include-possible/--no-include-possible` | Include `Possible` tier suggestions (score 20–39). When building an index, this defaults ON via the Index pipeline (the index is a recall surface; users filter via `swift-infer query --min-score`). Pass --no-include-possible to force Possible-tier suppression. |
| `--vocabulary <vocabulary>` | Path to a vocabulary file. When omitted, swift-infer falls back to the path in .swiftinfer/config.toml's [discover].vocabularyPath, then to the conventional .swiftinfer/vocabulary.json next to Package.swift. |
| `--config <config>` | Path to a config file. When omitted, swift-infer walks up from the target directory to the package root and looks for .swiftinfer/config.toml. |
| `--packs <packs>` | Comma-separated list of template packs to enable: numeric, serialization, collections, algebraic, concurrency (PRD §20.3). When omitted, all packs are enabled. |
| `--test-dir <test-dir>` | Path to the directory TestLifter scans for tests. When omitted, swift-infer walks up from the --target directory to find Package.swift, then scans <package-root>/Tests/ if it exists. |
| `--dry-run` | Report counts without writing the index. Useful for CI dashboards that summarize "what would the index update do" without mutating the persisted state. |
| `--scan-dependencies` | Also record type shapes for types declared in resolved dependencies (.build/checkouts). Off by default: it takes this package's typeShapes from 283 to 2,313 and the index to 3.4 MB, and the index keys on the BARE type name, so a wider population is where a name collision starts to matter. Turn it on when a law's carrier is declared in a dependency — it is what unblocks those declines. |
| `--fresh` | Drop the target's rows that this run didn't find. Without it they are kept as history, and only an older `lastSeenAt` tells a deleted function's row from a current one. Rows of other targets stay, unless their file is gone. A law that also needs a function of another target is dropped too: only `verify`'s scan of all of Sources/ finds those. So is a law whose test is gone from this target, though another target's test states it: indexing that target brings it back. |

### `query`

Query the SemanticIndex at `.swiftinfer/index.json` (PRD §20.1). Filter by template, type, tier, decision, or score; sorted by score descending.

| Flag | Description |
|---|---|
| `--directory <directory> Override the package root for default-mode walk-up.` |  |
| `--index-path <index-path>` | Path to a specific index file. When omitted, swift-infer walks up from the working directory to find Package.swift, then reads `<package-root>/.swiftinfer/index.json`. |
| `--template <template>` | Filter by template name (e.g. 'round-trip', 'idempotence'). |
| `--type <type>` | Filter by carrier type name. Pass 'none' to match free functions (typeName == nil). |
| `--tier <tier>` | Filter by tier: Strong, Likely, Possible, Suppressed, or Advisory. |
| `--decision <decision>` | Filter by recorded decision: accepted, rejected, skipped, acceptedAsConformance, or 'untriaged' (no decision yet). |
| `--min-score <min-score> Filter by score lower bound (inclusive). Entries with` | score < N are excluded. |
| `--family <family>` | Interaction-only: filter by invariant family (e.g. 'idempotence', 'referential-integrity', 'cardinality', 'biconditional', 'conservation'). Setting it excludes algebraic rows. |
| `--surface <surface>` | Which index surface to query: algebraic (pure-function laws), interaction (reducer / MVVM invariants), or all (default). |
| `--limit <limit>` | Cap output to the first N entries (after score-descending sort). |

### `docc`

Generate DocC docs for VERIFIED properties only (measured `bothPass` in verify-evidence). Inferred-but-unverified properties are never documented, nor are passes that left some actions untried or whose code has changed since. A change in a function that the tested one calls isn't noticed: run `verify` again first.

| Flag | Description |
|---|---|
| `--directory <directory> Override the package root for the index / evidence` | walk-up. |
| `--index-path <index-path>` | Path to a specific index file (default: <package-root>/.swiftinfer/index.json). |
| `--evidence-path <evidence-path>` | Path to a specific verify-evidence file (default: <package-root>/.swiftinfer/verify-evidence.json). |
| `--output <output>` | Output directory for the generated `.md` pages (default: <package-root>/.swiftinfer/docc). Point at a `<Target>.docc/Extensions` dir to feed a DocC catalog directly. |
| `--dry-run` | List what would be written without creating files. |

### `insights`

Cross-type design suggestions from the SemanticIndex (e.g. types sharing a monoid/semigroup shape). Read-only, author-facing.

| Flag | Description |
|---|---|
| `--directory <directory> Override the package root for the index walk-up.` |  |
| `--index-path <index-path>` | Path to a specific index file (default: <package-root>/.swiftinfer/index.json). |
| `--min-types <min-types> Minimum number of types sharing a structure before` | it's reported (default: 2). (default: 2) |
| `--include-possible` | Also consider Possible-tier rows (noisier; off by default — a shared shape at Possible is often coincidence). |

### `prove-then-show`

Verify every pick (incl. Possible-tier) and show what survives: Proven / Disproven / Unverifiable. The test-then-surface inversion of the hide-Possible default.

| Flag | Description |
|---|---|
| `--directory <directory> Override the working directory (defaults to the` | current dir). |
| `--target <target>` | SwiftPM target to index + verify (resolved to Sources/<target>). |
| `--corpus <corpus>` | Survey a registered corpus by id (see `swift-infer corpus`), resolving the tree, the target and the run label out of fixtures/corpora/manifest.json instead of the prompt. Mutually exclusive with --target and --directory: two sources of truth for which tree was surveyed is the defect this flag exists to remove. Warns, loudly and in the retained label, when the checkout has moved off the revision its baseline was measured at. |
| `--corpus-module <corpus-module>` | CURATED-CORPUS module name: a separate package consumed as a library, imported plainly. Omit when proving the package you are standing in — the survey then derives the module per entry and imports it `@testable`, which is what reaches `internal` symbols. |
| `--max-parallel <max-parallel>` | Max concurrent verifier builds (default 4). (default: 4) |
| `--budget <budget>` | large (default small). (default: standard) |
| `--template <template>` | Only verify picks from this template (e.g. 'commutativity'). |
| `--surface <surface>` | Which surface to prove: algebraic (default) or interaction (reducer/MVVM invariants). (default: algebraic) |
| `--family <family>` | Interaction only: restrict to one invariant family (e.g. 'idempotence'). |
| `--retain-run <retain-run>` | Retain this run's per-pick records to a JSON file so a later run can be diffed against it with `swift-infer survey-diff`. Write it somewhere COMMITTED — `fixtures/verify-runs/` — because `.swiftinfer/` is swept by `make clean-temp` and that is how the last four surveys were lost. |
| `--retain-label <retain-label>` | Human-readable name for the retained run, recorded in the file. Defaults to '<target> @ <revision>'. Names the ARM, not the file — a reader comparing two runs months apart needs to know what differed. |
| `--scan-dependencies` | Record type shapes for types declared in a DEPENDENCY, not just this package. Off by default for the reason `IndexCommand` gives: it took this repo's index from 283 shapes to 2,313 and 3.4 MB, and the index keys on the BARE type name, so a wider population is where a name collision starts to matter. Turn it on when a survey declines `unsupported-carrier` for a type the package does not declare. |

### `survey-diff`

Compare two retained prove-then-show runs row by row: which picks changed bucket, which changed only their decline cause, which came and went.

| Flag | Description |
|---|---|
| `--before <before>` | Path to the earlier retained run (JSON). |
| `--after <after>` | Path to the later retained run (JSON). |

### `corpus`

Show the subject codebases the toolchain is measured against, and whether each checkout still stands at the revision its baseline was taken at.

| Flag | Description |
|---|---|
| `--directory <directory> Repository root holding` | fixtures/corpora/manifest.json. |
| `--apparatus <apparatus> Show only corpora measured by one apparatus —` | prove-then-show, census, kit-suite-backtest, swiftorg-study, road-test, planted-defect. This is the question each of those used to answer from its own private list, which is why "the corpus" meant something different depending on which tool you had run. An unknown name is an error listing the known ones, not an empty report. |
| `--strict` | Exit non-zero when a corpus has moved off its pin or its tree is dirty — either makes a survey taken there incomparable with the retained baseline. A corpus that could NOT be checked does not fail the gate, because a clone absent on this machine is the ordinary case; it is reported, and the summary states how many of how many were actually read. |

### `census`

Count rows per template across registered corpora, recording which ones. Surveys each corpus named by --corpus, resolving its tree and target out of fixtures/corpora/manifest.json, and writes a run that records the corpus list by id alongside the counts. A census conclusion is only as wide as its corpus list, and this makes the list a fact of the run rather than prose written afterwards. It does not report which templates never fired: that needs a catalog of every template that could have fired, and no trustworthy runtime source for one exists. The counts are recorded so a reader can take that step against the catalog they mean.

| Flag | Description |
|---|---|
| `--corpus <corpus>` | Registry id to survey; repeat for several. See `swift-infer corpus`. |
| `--label <label>` | What this census is for, in a line. Recorded verbatim. (default: catalog health census) |
| `--out <out>` | Write the run here as JSON. Omit to print the table only. |
| `--include-possible/--no-include-possible` | Include below-cut conjectures. On by default: the standing census did. (default: --include-possible) |
| `--directory <directory> Override the working directory (defaults to the` | current one). |

### `known-properties`

List (and optionally verify) known algebraic properties on standard-library types — a provable seed of ground-truth.

| Flag | Description |
|---|---|
| `--type <type>` | Only show properties for this type (e.g. 'Set', 'Array'). |
| `--target <target>` | Scope to the standard-library types the target's source actually uses (scans Sources/<target>; a best-effort heuristic). |
| `--directory <directory> Override the working directory for the --target scan.` |  |
| `--verify` | Property-test each law live (generates + runs a stdlib-only Swift script). |

### `report`

One-glance overview of what SwiftInfer knows about this project (index + verify evidence + cross-type insights). Read-only.

| Flag | Description |
|---|---|
| `--directory <directory> Override the package root for the index walk-up.` |  |
| `--index-path <index-path>` | Path to a specific index file (default: <package-root>/.swiftinfer/index.json). |

### `suggest-refactors`

Surface carrier-aware refactor suggestions from `.swiftinfer/index.json` (PRD §20.1 use case). Read-only; never modifies source.

| Flag | Description |
|---|---|
| `--directory <directory> Override the package root for default-mode walk-up.` |  |
| `--index-path <index-path>` | Path to a specific index file. When omitted, swift-infer walks up from the working directory to find Package.swift, then reads `<package-root>/.swiftinfer/index.json`. |
| `--min-suggestions <min-suggestions>` | Filter clusters below this size (default 3). (default: 3) |
| `--shape <shape>` | Filter by cluster shape: algebraicStructure, idempotenceCluster, dualStyleCluster, roundTripCluster, generalCluster. |
| `--limit <limit>` | Cap output to the first N clusters. |
| `--speculative` | SPECULATIVE: copy the package, widen one `private`/`fileprivate` declaration, and report the laws that become visible WITH their verdicts. Emits a patch, not advice. Never modifies your tree. Expensive — one package snapshot and one verify workdir per candidate. |
| `--max-candidates <max-candidates>` | Cap speculative candidates. Each one costs a snapshot + a verify build. (default: 5) |

### `verify`

Compile and run a candidate property test (PRD §20.2 follow-up). Opt-in; nothing in discover/drift/accept changes. v1.42 supports round-trip suggestions on Complex<Double> carriers.

| Flag | Description |
|---|---|
| `--suggestion <suggestion>` | Hash prefix of the suggestion to verify. Matches the prefix of `SuggestionIdentity.hash` shown in the `discover` explainability block. If the prefix matches multiple suggestions an ambiguity error names the candidates; if it matches none an error names the closest few. **V1.50.B**: mutually exclusive with `--all-from-index`; exactly one of the two must be provided. |
| `--all-from-index` | Survey mode: load the SemanticIndex (default path or via --index-path) and run verify against every entry, emitting one JSON record per entry to stdout. Mutually exclusive with --suggestion. Parallelism controlled via --max-parallel. |
| `--max-parallel <max-parallel>` | Maximum concurrent verify subprocesses in --all-from-index survey mode. Each subprocess runs a fresh `swift build` + verifier-binary invocation; high parallelism saturates disk + file descriptors. Default 4. (default: 4) |
| `--template <template>` | Optional template-name filter for --all-from-index. Entries whose `templateName` doesn't match are skipped silently. Examples: round-trip, idempotence, commutativity, associativity, idempotence-lifted, dual-style-consistency, monotonicity. |
| `--target <target>` | SwiftPM target containing the suggestion's source. The verifier path-depends on that package and @testable-imports the module, which is what lets a law reach carriers and functions you defined. When omitted, it is derived from the entry's own source path (Sources/<target>/…). Pass it explicitly for a layout that derivation declines — a module inside a nested package, or sources outside Sources/. It also picks the row when more than one target states the law. |
| `--budget <budget>` | Trial budget for the property check. `standard` (N=1000) is the default since 2026-08-22. `small` (N=100) was, and was measured to miss real defects: it let a false law pass (`removingLastComponent` idempotence, which fails at 250) and let a planted defect through (a NUL-guard mutant, killed at 500). Raising it is close to free — a stub costs ~3.56s to BUILD and ~0.022s to run 100 trials, so N=1000 adds ~5ms, about 0.14% of the per-row cost. `small` remains available for a deliberately cheap sweep. Unknown values warn and fall back to `standard`. (default: standard) |
| `--index-path <index-path>` | Path to a specific index file. When omitted, swift-infer walks up to find Package.swift and reads `<package-root>/.swiftinfer/index.json` — reindexing it on demand from a whole-`Sources/` discover pass if it's missing or stale (V1.42.C.5). An index that can't be read stops the run and is left as it is: delete it to have it built anew, which loses when each suggestion was first seen. An explicit `--index-path` is used as-is and never auto-rebuilt. |
| `--corpus-module <corpus-module>` | For `--all-from-index` over a CURATED corpus: the corpus's module name — the verifier path-depends on the working-dir package + imports it so the corpus's own types resolve as carriers. Omit for library-carrier surveys (e.g. cycle27-surface). |
| `--emit-regression/--no-emit-regression` | Auto-generate a focused regression test from the minimal counterexample when verify finds one. Written to Tests/Generated/SwiftInfer/<template>/. Default: on for --suggestion, off for --all-from-index. |
| `--replay-only` | Re-check every recorded counterexample in .swiftinfer/verify-corpus.json (regression gate). Exits non-zero if any still fail, or can't be run, as when the code no longer compiles. |
| `--persist-evidence/--no-persist-evidence` | Persist this run's verdicts to .swiftinfer/verify-evidence.json (and the replay corpus). On by default. Pass --no-persist-evidence when the run is being COMPARED against that file: persisting first makes the comparison a comparison against this run's own output, which has silently produced a false "0 drift" twice. (default: --persist-evidence) |
| `--scan-dependencies` | When verify reindexes on demand, also record shapes for types declared in resolved dependencies. Off by default — see `index --scan-dependencies`. Without it, a law whose carrier is declared in a dependency keeps declining as `unsupported-carrier`. |
| `--fail-on-refutation` | Exit non-zero when any verified property is refuted — a counterexample found (measured-defaultFails, or a failed companion law) — in --suggestion and --all-from-index modes (CI gate). Errors, not-a-candidate declines, skipped entries and edge-case advisories do not trip it. Off by default — the tool's advisory, human-reviewed posture. |

### `accept-check`

Re-run the verify gesture for each accepted suggestion in `.swiftinfer/decisions.json` and report which previously-accepted properties still hold (PRD §17.2 5th metric — regression detection). Opt-in / human-driven; mirrors the `verify` posture.

| Flag | Description |
|---|---|
| `--decisions <decisions> Path to `.swiftinfer/decisions.json`. When omitted,` | swift-infer walks up from the working directory to find Package.swift, then reads <package-root>/.swiftinfer/decisions.json (mirrors `metrics` / `discover` / `drift`). |
| `--template <template>` | Optional template-name filter. Only re-check accepted decisions whose `template` matches. Useful for cycling through one template at a time without re-running the full accepted-decision walk. |
| `--budget <budget>` | Trial budget passed to each verify re-run. Same vocabulary as `verify --budget`: `standard` (N=1000, the default since 2026-08-22) or `small` (N=100, a deliberately cheap sweep — measured to miss real defects). Unknown values fall back to `standard` with a diagnostic. (default: standard) |
| `--index-path <index-path>` | Path to a specific SemanticIndex file, forwarded to each verify call. When omitted, verify resolves the conventional <package-root>/.swiftinfer/index.json (reindexing on demand if missing / stale, V1.42.C.5). |

### `discover-reducers`

List functions matching the three canonical reducer signatures (PRD v2.0 §6.2) under Sources/<target>/. Opt-in / human-driven; foundation for v2.0 M2+ interaction-invariant inference.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target to scan. Resolved to Sources/<target>/ relative to the working directory — mirrors `swift-infer discover --target`. |
| `--sources <sources>` | Path to a source directory to scan directly, bypassing the Sources/<target>/ convention. The Xcode escape hatch: an app has no SwiftPM target, so point this at the folder your .swift files live in. Mutually exclusive with --target; pass exactly one. |
| `--reducer <reducer>` | Optional `--reducer <typeName>.<funcName>` (or just `<funcName>` for free functions) pin. When present, the output is filtered to the single matching candidate; zero or multiple matches are an error (PRD §6.5 — never silently pick one). Module-prefixed pins (e.g. `MyModule.Inbox.body`) defer to v2.0 M2+ when multi-module plumbing lands. |

### `verify-value-semantics`

Verify value-semantics candidates under Sources/<target>/ and report confirmed leaks (copy-mutate-compare). Opt-in; spawns real builds, so it is slower than static discovery.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target to verify. Resolved to Sources/<target>/ relative to the working directory — mirrors `swift-infer discover --target`. |
| `--sources <sources>` | Path to a source directory to scan directly, bypassing the Sources/<target>/ convention. The Xcode escape hatch: an app has no SwiftPM target, so point this at the folder your .swift files live in. Mutually exclusive with --target; pass exactly one. |
| `--fail-on-leak` | Exit non-zero when any leak is confirmed (CI gate). Off by default — the tool's advisory, human-reviewed posture. |
| `--self-contained` | Package the target's sources as a standalone module instead of path-depending the working-directory package. Use for an isolated source dir with no external dependencies; the default reaches `internal` types + real dependencies in a proper SwiftPM package. |

### `verify-interaction`

Build + run a verifier executable against a discovered reducer to check it doesn't trap under random action sequences (PRD v2.0 §7.2). Opt-in / human-driven; the in-process verify counterpart to v1.42's algebraic-property `verify`.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target containing the reducer. Resolved to Sources/<target>/ relative to the working directory — mirrors `swift-infer discover-reducers`. Repeatable: with --all (M3), pass --target more than once to survey reducers across several modules in one run, each verified against its own library product. |
| `--reducer <reducer>` | Optional `<typeName>.<funcName>` (or just `<funcName>` for free functions) pin selecting which reducer to verify. Required when ≥ 2 reducer-shaped functions are detected; zero / multiple matches are an error. Module-prefixed pins (`MyModule.Inbox.body`) disambiguate across modules (M3); the single-reducer path verifies within the first --target. |
| `--user-module <user-module>` | Override the user module name imported by the synthesized verifier stub. Defaults to the target name. Set this when the SwiftPM target name doesn't match the actual module name (rare). |
| `--sequence-count <sequence-count>` | Number of action sequences the synthesized verifier runs in one invocation. Default 1024 matches PRD §15's "1k action sequences" perf-budget target. Tighten for faster smoke tests, widen for longer fuzzing campaigns. (default: 1024) |
| `--all` | Survey mode (cycle 114): discover every interaction-invariant identity in --target, run measured verify against each, record evidence to .swiftinfer/verify-evidence.json, and print a per-identity outcome summary. The campaign harvest step — one command instead of N hand-pinned runs. Ignores --reducer; narrow with --family. Bounded-parallel (see --max-parallel). |
| `--max-parallel <max-parallel>` | With --all, the maximum number of identities verified concurrently. Each is a real `swift build`, so concurrent builds contend for cores; default 4 (matches the algebraic `verify --all-from-index` survey). No-op without --all. (default: 4) |
| `--family <family>` | With --all, restrict the survey to one interaction-invariant family (e.g. `idempotence`). Unknown values are an error. No-op without --all. |
| `--trace-prefix-bias` | TestStore Trace Mining (Slice 3d) — also run each mined developer-authored ordering as a *prefix* extended by a random tail (mode (b) prefix-biased generation): reach the state the test set up, then explore outward. Off by default. |
| `--trace-markov` | TestStore Trace Mining (Slice 3e) — synthesize extra orderings from a first-order Markov model of the mined action transitions (mode (c)). Novel recombinations of observed steps; overfitting risk (§21 #4), so off by default. |

### `discover-interaction`

Surface candidate interaction invariants on reducer-shaped functions (PRD v2.0 §3.6 step 2). Conservation + Idempotence at M4.0 ship — both at default Possible visibility pending calibration (see PRD §3.5).

| Flag | Description |
|---|---|
| `--target <target>` | Name of a SwiftPM target containing reducer-shaped functions. Resolved to Sources/<target>/ relative to the working directory — mirrors `swift-infer discover-reducers` and `verify-interaction`. Pass more than once for multi-module discovery: candidates are tagged by their module and a module-qualified pin (`Bar.Counter.reduce`) disambiguates same-named reducers. |
| `--sources <sources>` | Path to a source directory to scan directly, bypassing the Sources/<target>/ convention. The Xcode escape hatch: an app has no SwiftPM target, so point this at the folder your .swift files live in. Repeatable, and mixable with --target — a workspace can hold a package and an app, and a survey should not have to choose. |
| `--reducer <reducer>` | Optional `<typeName>.<funcName>` (or `<funcName>`) pin selecting which reducer to analyze. When omitted, the engine runs against every detected reducer in the target. Module-prefixed pins (`MyModule.Inbox.body`) defer to M2+ when multi-module plumbing lands. |
| `--include-possible/--no-include-possible` | Surface .possible-tier suggestions in the output stream. PRD §3.5 corollary: every new family ships at default Possible visibility through three calibration cycles — pass --include-possible to see them before calibration promotes them to .likely / .strong. (default: --no-include-possible) |
| `--update-baseline` | Snapshot the current run's Strong-tier-or-Verified interaction-invariant suggestions to .swiftinfer/interaction-baseline.json. Used by `swift-infer drift-interaction` to compute "what's new since the last snapshot" — only Strong-tier-or-Verified suggestions added after this snapshot (and lacking a recorded decision) earn a drift warning. A rule reaches those tiers only by passing its check, so run `verify-interaction --all` first: a rule that wasn't checked since its file last changed is left out. The file is replaced, so name every target in one run. Filter is symmetric with InteractionDriftDetector + InteractionInvariantBridge — Possible / Likely / Suppressed are deliberately excluded so baseline + drift stay aligned. Honors --dry-run by skipping the write. Additive: the suggestion stream is still rendered. |
| `--interactive` | Walk the suggestions that the plain list shows one at a time, but those already accepted or rejected, prompting [A/C/s/n/?]. Pass --include-possible to be asked about the Possible ones too. Accept records `accepted` in .swiftinfer/interaction-decisions.json; Conformance records `accepted-as-conformance` (signals the invariant should be expressed as a SwiftPropertyLaws-side protocol); Skip / Reject behave as in v1 (skip re-surfaces, reject hides from future --interactive runs and drift warnings). To change a decision, use `accept-interaction`; with --sources, delete its record from that file instead. Mutually exclusive with --update-baseline; honors --dry-run by skipping the decisions write. (V1.98 cycle-95, PRD §9.4 per-suggestion form.) |
| `--interactive-bridges` | Run the M9 bridge-level N-arm interactive triage loop. Groups Strong-tier suggestions per reducer via InteractionInvariantBridge, then walks each bridge with a `[A/1/2/.../s/n/?]` prompt: A=accept all peers as kit-side conformance; numeric arms accept individual peers; n rejects all; s skips. Records decisions to .swiftinfer/interaction-decisions.json per-invariant. Mutually exclusive with --interactive and --update-baseline; warns + falls back to per-suggestion triage if --interactive is also set. Bridges only fire at Strong tier (calibration-gated), so the loop is a no-op until calibration promotes a family. (V1.109 cycle-103c, PRD §9.4 full N-arm form.) |
| `--dry-run` | Suppress writes during --update-baseline, --interactive, or --interactive-bridges. For --update-baseline the would-be file path is reported on stdout; for the interactive triages the loop runs but the decisions JSON write is skipped. No-op without one of those flags. |

### `drift-interaction`

Diff current interaction-invariant suggestions against an interaction-baseline; warn (non-fatally) on new Strong-tier candidates. A rule about state is that only once it has passed its check, so this needs the results `verify-interaction --all` keeps in `.swiftinfer/verify-evidence.json`; without them it never warns.

On a build server, run `verify-interaction --all` before it, or give it that file. A result counts only until the reducer's file changes. "No drift detected." covers only the rules that were checked.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target containing reducer-shaped functions. Resolved to Sources/<target>/ relative to the working directory — mirrors `swift-infer discover-interaction` and `verify-interaction`. |
| `--baseline <baseline>` | Path to the interaction-baseline file. When omitted, drift walks up from the target directory to the package root and looks for .swiftinfer/interaction-baseline.json. |
| `--reducer <reducer>` | Optional `<typeName>.<funcName>` (or `<funcName>`) pin selecting which reducer to diff. When omitted, drift runs against every detected reducer in the target. |

### `accept-interaction`

Record a decision against an interaction-invariant suggestion identity (`.swiftinfer/interaction-decisions.json`). Minimal recorder — the interactive triage UI is a separate follow-up.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target. Mirrors `discover-interaction`. |
| `--identity <identity>` | 16-char uppercase hex identity hash of the suggestion to record a decision against, with or without the `0x` it is printed with. Find this via `discover-interaction`. |
| `--decision <decision>` | Decision to record: `accepted`, `accepted-as-conformance`, `rejected`, or `skipped`. Matches `InteractionDecision`'s rawValues. |
| `--decisions <decisions> Optional path to` | `.swiftinfer/interaction-decisions.json`. When omitted, walks up from the target directory to find Package.swift. |

### `accept-check-interaction`

Re-run verify-interaction for each accepted decision in .swiftinfer/interaction-decisions.json and report which previously-accepted invariants still hold (PRD §17.2 5th metric — interaction analog). Opt-in / human-driven.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target. Mirrors `discover-interaction`. |
| `--family <family>` | Optional family-name filter (`conservation`, `idempotence`, `cardinality`, `referential-integrity`, `biconditional`). Restricts the rerun to one family at a time. |
| `--decisions <decisions> Path to `.swiftinfer/interaction-decisions.json`.` | When omitted, walks up from the target directory to find Package.swift. |

### `metrics-interaction`

Aggregate `.swiftinfer/interaction-decisions.json` into per-family acceptance rates (PRD §19).

| Flag | Description |
|---|---|
| `--directory <directory> Override the package root for default-mode walk-up.` |  |
| `--decisions <decisions> Path to a `.swiftinfer/interaction-decisions.json`` | file. Repeatable; multiple paths are merged. |
| `--format <format>` | Output format: markdown (default) \| plain. (default: markdown) |

### `accept-bridge`

Record a decision against a BridgeSuggestion identity (`.swiftinfer/interaction-decisions.json`). Scripted analog of the `--interactive-bridges` triage loop.

| Flag | Description |
|---|---|
| `--target <target>` | Name of the SwiftPM target. Mirrors `discover-interaction`. |
| `--identity <identity>` | 16-char uppercase hex identity hash of the BridgeSuggestion, with or without the `0x` it is printed with. Find via `discover-interaction --interactive-bridges`. |
| `--decision <decision>` | Decision to record: `accepted-as-conformance` or `rejected`. Plain `accepted` / `skipped` are NOT valid for bridges (bridges imply protocol conformance commitment per PRD §9.4). |
| `--peer <peer>` | Optional 1-based peer index. When present, scopes the decision to that peer's invariants only. When omitted, applies the decision to every peer's invariants in the bridge. |
| `--decisions <decisions> Optional path to` | `.swiftinfer/interaction-decisions.json`. When omitted, walks up from the target directory to find Package.swift. |

### Exit codes

| Subcommand | 0 (success) | non-zero |
|---|---|---|
| `discover` | always (validation errors throw with ArgumentParser exit) | bad `--target`, missing `Sources/<target>/`, malformed flags |
| `drift` | always (drift never fails) | bad `--target`, missing `Sources/<target>/`, malformed flags |
| `convert-counterexample` | success | invalid `--template`, missing required flags for the template, package root not found |
| `metrics` | success | missing decisions file (when `--decisions` is explicit), malformed JSON beyond what the loader can recover from |
| `verify` | every run that completes, including one that finds a counterexample (unless `--fail-on-refutation`) | argument errors; a `--suggestion` the index cannot resolve, or one verify declines or cannot build; `--replay-only` when a recorded counterexample still fails or can't be run; `--fail-on-refutation` when any verified property is refuted (`measured-defaultFails`, or a failed companion law). Under `--all-from-index` a per-entry error or decline is a record in the stream, not an exit status |

The non-fatal posture for `discover` + `drift` is deliberate (PRD §3 non-goal: "never fails the build"). To gate CI on suggestions, parse stderr.

Malformed `vocabulary.json` and `config.toml` produce stderr warnings but do not throw — the loader falls back to defaults and continues.

---

## Templates

Each template fires under specific shape conditions and contributes signals to a score. Score ≥ 75 → Strong; 40–74 → Likely; 20–39 → Possible (hidden by default); < 20 or any veto → Suppressed.

| Template | Property | Trigger shape |
|---|---|---|
| `idempotence` | `f(f(x)) == f(x)` | Single-param `(T) -> T`; curated verb (normalize, canonicalize, trim, flatten, sort, deduplicate, sanitize, format) or vocabulary match |
| `round-trip` | `g(f(x)) == x` | Function pair `(T) -> U` + `(U) -> T`; curated inverse pair or vocabulary match |
| `inverse-pair` | `g(f(x)) == x` | Same shape as round-trip, where `T` isn't known to be `Equatable`; curated inverse pair or `inversePairs` vocabulary match |
| `commutativity` | `f(a, b) == f(b, a)` | `(T, T) -> T`; curated verb (add, combine, merge, union, intersect) |
| `associativity` | `f(f(a, b), c) == f(a, f(b, c))` | `(T, T) -> T`; reuses commutativity verb list; +20 when corpus uses the function as a reducer |
| `identity-element` | `f(x, e) == x` for some `e` | `(T, T) -> T` plus a constant named `empty`, `zero`, `identity`, `none`, `default` |
| `monotonicity` | `a <= b ==> f(a) <= f(b)` | Single-param `(T) -> U` where `U` is Comparable (`Int`, `Double`, `Float`, `String`, `Date`, `Duration`); curated verbs (length, count, size, priority, score, depth, height, weight) or `Count`/`Size` suffix |
| `invariant-preservation` | `inv(f(x)) == inv(x)` | `@CheckProperty(.preservesInvariant(\.path))` annotation (+80, the only signal — annotation-driven only) |
| `model-law` | `(a.union(b)).contains(x) == (a.contains(x) \|\| b.contains(x))` | A curated set operation (`union`, `intersection`, `symmetricDifference`, `subtracting`) of shape `(T) -> T`, **plus** a positional `contains(_:) -> Bool` over an *element* on the same carrier (+40 name, +30 shape, +10 when ≥3 operations co-occur). A `contains(_ member: Self)` is a subset test, not membership, and is rejected |
| `count-invariance` | `f(xs).count == xs.count` | TestLifter-only — fires from `assert(f(x).count == x.count)` test bodies |
| `reduce-equivalence` | `xs.reduce(seed, op) == xs.alternativeReduce(seed, op)` | TestLifter-only — fires from `assert(xs.reduce(...) == xs.reversed().reduce(...))` shapes |

**Per-template scoring breakdown:**

```
idempotence:           +30 typeSymmetrySignature
                       +40 exactNameMatch (curated or vocabulary)
                       +20 selfComposition (body uses self-composition)
                          veto: nonDeterministicBody

round-trip:            +30 typeSymmetrySignature
                       +40 exactNameMatch (curated or vocabulary)
                       +35 discoverableAnnotation (both halves share @Discoverable group)
                          veto: nonDeterministicBody

commutativity:         +30 typeSymmetrySignature
                       +40 exactNameMatch
                       -30 antiCommutativityNaming (subtract, divide, prepend, append, etc.)
                       -10 floatingPointStorage (Float / Double / CGFloat parameter)
                          veto: nonDeterministicBody

associativity:         +30 typeSymmetrySignature
                       +40 exactNameMatch
                       +20 reduceFoldUsage (corpus-wide reducer detection)
                       -10 floatingPointStorage
                          veto: nonDeterministicBody

identity-element:      +30 typeSymmetrySignature
                       +40 exactNameMatch (identity constant naming)
                       +20 reduceFoldUsage
                          veto: nonDeterministicBody

inverse-pair:          +25 typeSymmetrySignature (lower than round-trip)
                       +10 exactNameMatch (lower; ships at Possible tier)
                       -10 floatingPointStorage
                          veto: nonDeterministicBody

monotonicity:          +25 orderedCodomainSignature
                       +10 exactNameMatch
                          veto: nonDeterministicBody

invariant-preservation:+80 discoverableAnnotation (@CheckProperty)
                          veto: nonDeterministicBody
```

Cross-validation from TestLifter adds **+20** to any template whose `(templateName, callee)` matches a TestLifter detector hit (PRD §4.1).

**Advisory templates** — surfaced at `Tier.advisory` (no score; comment-only writeouts):

| Template | Trigger | Writeout |
|---|---|---|
| `equivalence-class` | TestLifter sees a binary or N-class predicate partition (Valid/Invalid markers, MarkerSet enums) with both buckets ≥ 3 sites | `Tests/Generated/SwiftInfer/equivalence-class/EquivalenceClasses_<predicate>[_<markerSetName>].swift` |
| `consumer-producer-chain` | TestLifter sees a function whose argument is reliably the output of another function, with the chain not forming a round-trip | `Tests/Generated/SwiftInfer/consumer-producer-chain/<consumer>_<producer>.swift` |

---

## TestLifter detectors

The TestLifter pass scans the test target for assertion shapes that imply a property the TemplateEngine also surfaced — agreement adds a `+20` cross-validation signal. Detectors that have no TemplateEngine counterpart (equivalence-class, consumer-producer-chain) emit advisory-only suggestions.

| Detector | Shape | Emits | Weight |
|---|---|---|---|
| `AssertAfterTransformDetector` (M1) | `assert(g(f(x)) == x)` | `round-trip` cross-validation | +20 |
| `AssertAfterDoubleApplyDetector` (M2) | `assert(f(f(x)) == f(x))` | `idempotence` cross-validation | +20 |
| `AssertSymmetryDetector` (M3) | `assert(f(a, b) == f(b, a))` | `commutativity` cross-validation | +20 |
| `AssertOrderingPreservedDetector` (M5) | `assert(a < b && f(a) <= f(b))` | `monotonicity` cross-validation | +20 |
| `AssertCountChangeDetector` (M5) | `assert(f(x).count == x.count)` | `count-invariance` (invariant-preservation cluster) | +20 |
| `AssertReduceEquivalenceDetector` (M5) | `assert(xs.reduce(...) == xs.reversed().reduce(...))` | `associativity` (via reduce-equivalence) | +20 |
| `PredicateEquivalenceClassDetector` (M11) | Binary partition (`Valid`/`Invalid` markers) with both buckets ≥ 3 sites | `equivalence-class` advisory | n/a (advisory) |
| `NClassEquivalenceClassDetector` (M13.2) | N-way partition over a `MarkerSet` (≥ 3 markers, each ≥ 3 sites) | `equivalence-class` advisory | n/a (advisory) |
| `ConsumerProducerChainDetector` (M16) | `f(g(x))` chain across ≥ 3 sites; producer is generatable, no inverse named | `consumer-producer-chain` advisory | n/a (advisory) |

**Counter-signals (M7):** `-25` to a TestLifter cross-validation suggestion when the body uses asymmetric assertions (`XCTAssertGreaterThan`, etc. — the test exercises a *non-symmetric* property of the same function).

**Skip honoring (M6.1+):** TestLifter respects the same `// swiftinfer: skip <hash>` annotations the TemplateEngine does — see [skip annotation syntax](#skip-annotation-syntax).

---

## Inferred preconditions

When TestLifter sees ≥ 3 test sites passing the same callee with concrete literal values, it infers a precondition pattern and surfaces it as an advisory comment in the generated property test (PRD §7.8 first example, M9 + M15).

| Pattern | Trigger condition | Suggested generator |
|---|---|---|
| `.positiveInt` | All observed `Int` literals > 0 | `Gen.int(in: 1...)` |
| `.nonNegativeInt` | All observed `Int` literals ≥ 0 | `Gen.int(in: 0...)` |
| `.negativeInt` | All observed `Int` literals < 0 | `Gen.int(in: ...(-1))` |
| `.intRange(low, high)` | Int literals ∈ `[low, high]`; ≥ 2 distinct | `Gen.int(in: low...high)` |
| `.nonEmptyString` | All observed `String` literals non-empty | (advisory comment; no generator) |
| `.stringLength(low, high)` | String lengths ∈ `[low, high]`; ≥ 2 distinct | `Gen.string(of: low...high)` |
| `.constantBool(value)` | All observed `Bool` literals == `value` | (advisory comment; opposite case untested) |
| `.positiveDouble` | All observed `Double` literals > 0 (finite) | `Gen.double(in: 0.0.nextUp...)` |
| `.nonNegativeDouble` | All observed `Double` literals ≥ 0 (finite) | `Gen.double(in: 0.0...)` |
| `.negativeDouble` | All observed `Double` literals < 0 (finite) | `Gen.double(in: ...0.0.nextDown)` |
| `.doubleRange(low, high)` | `Double` literals ∈ `[low, high]`; ≥ 2 distinct (finite) | `Gen.double(in: low...high)` |

**Threshold:** Minimum 3 distinct test sites observing the same callee + parameter (`PreconditionInferrer.minimumSiteCount`).

**Negative numbers:** `-5` and `-0.5` count like any other number. A range that ends below zero has its upper bound in brackets, `Gen.int(in: -5...(-1))`, as Swift reads `...-` as one operator.

**Calls that are left out:** a call with any argument that isn't a literal, such as a variable, is left out whole and doesn't stop the hint. That is deliberate: otherwise one test that passes a variable would cost the type every hint. So a hint speaks only for the calls it could read, and says how many they are.

**Priority (M9 OD #4):** Range patterns (`intRange`, `stringLength`, `doubleRange`) preempt sign-bound patterns when ≥ 2 distinct values are observed. So 5 sites with values `{2, 4, 6, 8, 10}` produce `.intRange(2, 10)` rather than `.positiveInt`.

**Hex / scientific / underscore handling:** `0x...` literals are explicitly rejected by the integer detector (M9) and the double detector (M15) — the textual proxy is intentionally narrow to avoid surface-area bugs. Underscore-separated literals are tolerated. Non-finite doubles (`.nan`, `.infinity`) are killed by an `!isFinite` defensive check.

The advisory surfaces in the generated property test as a comment block above the generator:

```swift
// Inferred precondition: ratio — all observed values are in [1.5, 5.5]
// Generator: Gen.double(in: 1.5...5.5)
```

---

## Inferred domains

When the TestLifter pass sees a function whose argument is reliably the output of another function, it surfaces a `DomainHint` that overrides the generator with the producer's output (PRD §7.8 second example).

**`HintOrigin`:**

| Origin | Source | Generator override |
|---|---|---|
| `.roundTripPair` (M10) | `(forward, reverse)` pair where the reverse-side test corpus uniformly receives forward-side output | `Gen<T>.map(forward)` (when not vetoed) |
| `.consumerProducerChain` (M16) | General `f(g(x))` chain across ≥ 3 sites | comment-only advisory (no generator override; see consumer-producer-chain template above) |

**Threshold:** ≥ 3 sites (mirrors M4.3 + M9).

**`ProducerVetoReason` enum:**

| Veto | Trigger | Effect |
|---|---|---|
| `.producerThrows` | Producer is `throws` (or `try`/`try?`/`try!` is in the chain) | Comment-only fallback; no `Gen<T>.map(producer)` |
| `.producerAsync` | Producer is `async` (or `await` is in the chain) | Comment-only fallback |
| `.producerMultiArg` | Producer takes > 1 argument | Comment-only fallback |
| `.producerArgNotGeneratable` | Producer's argument type is not auto-generatable (`DerivationStrategist` returns `.todo` or `.userGen`) | Comment-only fallback |

When vetoed, the hint renders as a comment that names the veto reason rather than emitting a wrong generator.

**Type-alignment (M16):** Consumer-producer chain detection requires the producer's return type and the consumer's parameter type to match by **textual** type name (not the SemanticIndex — that's deferred to v1.5+). Aliases and `where`-clause constraints can produce false negatives here; this is a conservative-bias tradeoff per PRD §3.5.

---

## Equivalence-class hints

Two flavors, both advisory-tier, both writing comment-only files.

**`EquivalenceClassHint` (M11, two-class):**

| Field | Type | Notes |
|---|---|---|
| `predicateName` | `String` | Function name being partitioned |
| `argTypeName` | `String` | Type `T` over which generators are constructed |
| `positiveMarker` | `String` | Positive-bucket marker name (e.g. `"Valid"`) |
| `negativeMarker` | `String` | Negative-bucket marker name (e.g. `"Invalid"`) |
| `positiveSiteCount` | `Int` | ≥ 3 |
| `negativeSiteCount` | `Int` | ≥ 3 |
| `predicateVeto` | `PredicateVetoReason?` | Veto when predicate `throws`, `async`, multi-arg, or arg not generatable |
| `suggestedPositiveGenerator` | `String` | `Gen<T>.filter(predicate)` or comment text |
| `suggestedNegativeGenerator` | `String` | `Gen<T>.filter { !predicate($0) }` or comment text |
| `coversDomain` | `Bool` | Syntactic domain coverage (M13.3): true when both `XCTAssertTrue` and `XCTAssertFalse` cases exist with no `!` negation |

**`NClassEquivalenceClassHint` (M13, N-class):**

| Field | Type | Notes |
|---|---|---|
| `predicateName` | `String` | Function name |
| `argTypeName` | `String` | Argument type |
| `returnTypeName` | `String` | Predicate return type (typically an enum) |
| `markerSetName` | `String` | `MarkerSet` name (used as a file-naming suffix) |
| `markers` | `[String]` | Ordered marker names that reached the ≥ 3 threshold |
| `siteCountsByMarker` | `[String: Int]` | Per-marker site counts, each ≥ 3 |
| `predicateVeto` | `PredicateVetoReason?` | Same veto reasons as `EquivalenceClassHint` |
| `suggestedGeneratorsByMarker` | `[String: String]` | Per-bucket generator expressions |
| `coversDomain` | `Bool` | Enum-case exhaustiveness (M14): true when every `enumCaseNames` entry on the same target is matched by a marker |

**`PredicateVetoReason` enum:**

| Veto | Trigger |
|---|---|
| `.predicateThrows` | Predicate is `throws` |
| `.predicateAsync` | Predicate is `async` |
| `.predicateMultiArg` | Predicate takes > 1 argument |
| `.predicateArgNotGeneratable` | `DerivationStrategist` cannot synthesize a generator for the argument |
| `.predicateReturnNotEquatable` | Predicate's return type is not `Equatable` (M13.2 textual proxy) |

**Marker pairs / sets** — defaults curated in `MarkerTable.curatedPairs` (M13.1):

```
MarkerPair: Valid/Invalid, Success/Failure, Accept/Reject,
            Pass/Fail, Allowed/Forbidden
MarkerSet:  (no curated defaults — supply via vocabulary.json)
```

Project-extensible via `vocabulary.json`'s `markerPairs` and `markerSets` keys — see [vocabulary.json schema](#vocabularyjson) below.

---

## Signals and scoring

Every suggestion's score is the sum of its signal weights. Signal weights are static defaults today (PRD §4.1); v1.4 calibration (PRD §17.3) adjusts them empirically based on `decisions.json` data.

**Positive signals:**

| Kind | Default weight | Used by |
|---|---|---|
| `.exactNameMatch` | +40 (round-trip, idempotence, commutativity, associativity, identity-element); +10 (inverse-pair, monotonicity) | Curated naming or vocabulary inverse-pair / verb match |
| `.typeSymmetrySignature` | +30 (most templates); +25 (inverse-pair) | Symmetric-type signature shape |
| `.orderedCodomainSignature` | +25 | Monotonicity (Comparable codomain) |
| `.discoverableAnnotation` | +35 (round-trip cross-pair group); +80 (invariant-preservation `@CheckProperty`) | `@Discoverable(group:)` or `@CheckProperty(.preservesInvariant(...))` |
| `.reduceFoldUsage` | +20 | Associativity (corpus uses function as a reducer); identity-element (accumulator-with-empty-seed) |
| `.selfComposition` | +20 | Idempotence (function calls itself in body) |
| `.crossValidation` | +20 | TestLifter detector match on `(template, callee)` |
| `.algebraicStructureCluster` | (defined; not active in M1 templates) | Reserved |
| `.testBodyPattern` | (defined; not active) | Reserved |
| `.samplingPass` | (defined; not active) | Reserved |

**Negative signals (dock weight, not veto):**

| Kind | Default weight | Used by |
|---|---|---|
| `.antiCommutativityNaming` | -30 | Commutativity, when name matches anti-verb (subtract, difference, divide, apply, prepend, append, concat, concatenate, concatenated) |
| `.floatingPointStorage` | -10 | Commutativity, associativity, inverse-pair, when the parameter type is `Float` / `Double` / `CGFloat` / `Float32` / `Float64` / `Float80` (FP arithmetic isn't truly associative; counter-signal per V1.4.3) |
| `.sideEffectPenalty` | (defined; not active) | Reserved |
| `.generatorQualityPenalty` | (defined; not active) | Reserved |
| `.asymmetricAssertion` | (defined; not active in scoring; -25 in TestLifter counter-signal) | Reserved on the score path |

**Veto signals (force `.suppressed`):**

| Kind | Trigger |
|---|---|
| `.impureSubject` | A function that the suggestion rests on depends on something outside it, or changes it: see below |
| `.nonDeterministicBody` | `FunctionSummary.bodySignals.hasNonDeterministicCall == true` (system clock, `Date()`, `random*`, network calls, etc.) — applied by all templates with body-signal access |
| `.nonEquatableOutput` | The law compares results of a type that its target declares and no file makes `Equatable`: see below |

Veto weight is `Int.min` per `Signal.vetoWeight`; any non-empty veto on a suggestion drops its tier to `.suppressed` regardless of positive contributions.

---

## Tier definitions

Score → Tier (`Sources/SwiftInferCore/Tier.swift`):

| Tier | Score range | Visible by default | Triggers drift | Triageable in `--interactive` |
|---|---|---|---|---|
| `.strong` | ≥ 75 | yes | yes | yes |
| `.likely` | 40 – 74 | yes | no | yes |
| `.possible` | 20 – 39 | no (set `--include-possible`) | no | yes (when visible) |
| `.suppressed` | < 20 OR any veto | no (never shown) | no | no |
| `.advisory` | n/a (set explicitly) | yes | no | yes (with comment-only writeout) |

**Tier labels** (rendered in the suggestion block):

| Tier enum case | Label string |
|---|---|
| `.strong` | `"Strong"` |
| `.likely` | `"Likely"` |
| `.possible` | `"Possible"` |
| `.suppressed` | `"Suppressed"` |
| `.advisory` | `"Advisory"` |

`.advisory` is set explicitly by templates that surface comment-only suggestions (M11+ equivalence-class, M16 consumer-producer-chain). It is never derived from a score.

---

## Vetoes

Vetoes are signals that force `Tier.suppressed` regardless of accumulated weight. These three judge the code itself. Others come from elsewhere, such as a `@lint.effect non_idempotent` comment, or a protocol conformance that already covers the law.

### `.nonDeterministicBody`

Fires when the function body calls a non-deterministic API. The detector is a textual heuristic (`FunctionSummary.bodySignals.nonDeterministicAPIsDetected`); recognized non-determinism sources include:

- `Date()`, `Date.now`, `Date.timeIntervalSinceReferenceDate`, and any other use of `Date` or `UUID` that makes a value: see below
- `Calendar`, `DateFormatter`, `ISO8601DateFormatter`
- `random()`, `random(in:)`, `randomElement()`
- `URLSession`, `URLRequest`, `URL.dataTask`, network shorthands
- `FileManager`, `FileHandle.standardInput`
- `getenv`, `ProcessInfo.processInfo.environment`
- Mutex / lock APIs that block on shared state

**A date or a UUID that is made from a value counts too.** `Date(timeIntervalSince1970: seconds)`, `Date(timeIntervalSinceReferenceDate: seconds)`, `UUID(uuidString: text)`, `Date.distantPast` and `Date.distantFuture` give the same answer every time and read no clock, and still rule a function out. This is deliberate: it is better to leave out too much than to suggest a rule for a function that reads the clock, as `Date(timeIntervalSinceNow:)` does. So code that turns dates or identifiers into numbers or text and back gets no round trip, and nothing says so. Only the spelled-out name is looked for: a function that returns a `Date` and writes `.init(timeIntervalSince1970: seconds)` or `.distantPast` isn't ruled out.

Applied by: idempotence, round-trip, commutativity, associativity, identity-element, inverse-pair, monotonicity, invariant-preservation.

When fired, the rendered explainability block surfaces the API name(s) so the developer can see *why* the suggestion was vetoed (and decide whether to refactor the function for testability).

### `.impureSubject`

Fires when a function the suggestion rests on is seen to depend on something outside it, or to change it. Examples are `FileManager`, `UserDefaults`, `URLSession`, `Process`, `print`, `NSLog`, `Date.now` and `Calendar.current`, a write to a static variable through `Self` or the type's name, `async`, and a call to a free function that does one of these and can't throw. That function has to be in the code that is scanned: with `--target`, one in another target isn't seen. A possible crash (`!`, `try!`, `precondition`, `fatalError`) counts as well, because a generated test doesn't know which inputs to avoid. Running the test would run that code.

It makes no difference whether the function is marked `throws`. Only one thing is different there: a `try` on a call that can't be followed says nothing about what the call does, so it doesn't count.

Applied by: every template, and the laws written for `--seeds`. Exceptions: `input-totality` is still suggested for a function that has only a possible crash in its body against it, since a crash is what it looks for, and so is `codable-round-trip` for an `encode(to:)`. A possible crash in a parameter's default value still rules the function out. `replay-idempotence` is still suggested for a handler that throws, since it is about the handler's effect, and accepting it writes a test that calls nothing until you complete it. One such handler is left out: one that calls a free function of the package as above and also has a `try` that can't be followed, or anything else against it. Marking an `async` function `@ClockDeterministic` exempts it only from being ruled out for `--seeds`.

A suggestion for a pair is left out if either function is ruled out. If the other one is named in `--seeds` and has no suggestion left, it gets the laws that a seeded function without one gets: `determinism`, or `mutator-determinism` and `mutator-idempotence` for a `pure-mutator` seed. Accepting one writes a test that runs the function, so check first what a `try` in it calls.

### `.nonEquatableOutput`

Fires when the law compares results with `==` and their type has none, since `f(f(x)) == f(x)` can't be written for it. Only on proof: the type is declared in the function's own target, and nothing that `discover` reads gives the type a route to `==`. It looks for

- `Equatable`, or a protocol that refines it, in the type's declaration or an extension, directly or through the project's own protocols and superclasses
- a `==` written for the type
- an enum whose cases carry no values, which Swift makes `Equatable` by itself
- any of these in the test targets that test the code, and in the targets that those depend on. An Xcode project has no manifest that names them, so pass `--test-dir`. Nor does it have one that tells its targets apart, so they count as one

So a type passes if `discover` can't tell: one from another module or another target of the package, one that inherits from a class or conforms to a protocol that it can't see (`NSObject`, `View`), one with a macro that may add a conformance, a method on a protocol that gives back `Self`, or a name that may mean a generic parameter or an associated type, such as `Element` in an extension of `Array` or in a type that conforms to `Collection`. `[Item]`, `Item?`, a dictionary or a tuple is judged by what it holds, but `Result<Item, Never>`, where `Result` can be a type of your own, passes.

Applied by: idempotence, involution, role-closure, binary-idempotence, commutativity, associativity, identity-element, dual-style-consistency. Not by round-trip and inverse-pair, where accepting one for such a type writes no test, and says why.

With `--seeds`, a function that such a law is about, each half of a pair included, gets no law of its own that needs the same `==`, and a note says so: not `f(x) == f(x)` if it gives back a value of that type, nor the two laws of a mutator if it changes one. One whose seed says what to declare `Equatable` first keeps them, with that advice. So does a function that no such law was found for, even if its own need that `==`: `negate()`, say, which isn't idempotent by its name, or a mutator whose other half calls `Int.random`. Add the conformance before you accept those.

---

## RefactorBridge protocol clusters

When discover detects multiple template suggestions on the same type that together imply protocol conformance, RefactorBridge promotes those suggestions to a `B` (or `B'`) arm in the interactive triage prompt. Accepting writes a conformance extension instead of (or alongside) a property-test stub.

**Promotion table** (`Sources/SwiftInferCLI/RefactorBridgeOrchestrator.swift`):

| Evidence on type T | Proposal | Witnesses (kit's required ops) |
|---|---|---|
| `associativity` | `Semigroup` | `combine` |
| `associativity` + `identity-element` | `Monoid` | `combine`, `identity` |
| `associativity` + `identity-element` + `commutativity` | `CommutativeMonoid` | `combine`, `identity` |
| `associativity` + `identity-element` + inverse-element | `Group` | `combine`, `identity`, `inverse` |
| `associativity` + `commutativity` + `idempotence` (± `identity-element`) | `Semilattice` | `combine`, `identity` |
| Semilattice + set-named op (`union`, `intersect`, `subtract`) | `SetAlgebra` (secondary) | set ops |
| Per-op: associativity + identity (additive AND multiplicative) | `Numeric` / `Ring` (secondary) | additive + multiplicative ops |

**Writeout path:** `Tests/Generated/SwiftInferRefactors/<TypeName>/<ProtocolName>.swift` (PRD §16 #1).

**Primary vs. secondary arm.** The interactive prompt renders position 0 in the proposal list as `B` and position 1+ as `B'` (alias `c`). Order:

- Single proposal → `[A/B/s/n/?]`
- Two proposals (peer / incomparable arms, e.g. `CommutativeMonoid` + `Group`) → `[A/B/B'/s/n/?]`
- More than two → only the first two are exposed as arms; the rest re-surface on subsequent runs after one is accepted.

**One-conformance-per-type-per-run.** Once a `B` (or `B'`) is accepted for a type during a single `--interactive` walk, subsequent suggestions on that type collapse back to `[A/s/n/?]`. RefactorBridge intentionally does not let a single run write conflicting conformances (e.g. `B` Semigroup and `B'` Monoid on the same type).

**Kit-side gaps** (as of v1.4):

- `Ring`: Numeric is the canonical writeout target per PRD §5.4 row 5 — no separate Ring extension.
- `CommutativeGroup`: M8.4.b.1 emits separate proposals when both `Group` + `CommutativeMonoid` apply; no `CommutativeGroup` extension.
- `Group acting on T`: Function-space carrier doesn't fit the per-type protocol shape.

---

## File schemas

### `decisions.json`

Path: `<package-root>/.swiftinfer/decisions.json`. Committed; hand-editable.

```json
{
  "schemaVersion": 2,
  "records": [
    {
      "identityHash": "AB12CD34EF567890",
      "template": "round-trip",
      "scoreAtDecision": 90,
      "tier": "strong",
      "decision": "accepted",
      "timestamp": "2026-05-07T10:30:00Z",
      "signalWeights": [
        { "kind": "typeSymmetrySignature", "weight": 30 },
        { "kind": "exactNameMatch", "weight": 40 }
      ]
    }
  ]
}
```

| Field | Type | Notes |
|---|---|---|
| `schemaVersion` | Int | Current: `2`. v1 readers fail on records using `acceptedAsConformance`; loader warns when schemaVersion exceeds known max. |
| `records[].identityHash` | String | 16-char uppercase hex; no `0x` prefix on disk. Identity is canonical per PRD §7.5. |
| `records[].template` | String | Template name (e.g. `"round-trip"`). |
| `records[].scoreAtDecision` | Int | Score at the moment of triage. Frozen — does not update if scoring weights change later. |
| `records[].tier` | String | `"strong"` / `"likely"` / `"possible"` / `"suppressed"`. (`"advisory"` for advisory templates.) |
| `records[].decision` | String | `"accepted"` / `"acceptedAsConformance"` / `"rejected"` / `"skipped"`. |
| `records[].timestamp` | ISO 8601 String | UTC. |
| `records[].signalWeights[]` | Array | Each entry: `{ "kind": "<Signal.Kind>", "weight": <Int> }`. Captures the score breakdown at decision time so metrics can analyze signal-by-signal acceptance. |

**Merge semantics** (`Decisions.merge(_:)`): keyed by `identityHash`; on collision, the record with the larger `timestamp` wins. Output records are sorted by `(timestamp, identityHash)` for byte-stability. The merged `schemaVersion` takes the higher of the two inputs.

**Schema migration:**

- v1 → v2: `Decision.acceptedAsConformance` added in M7.5. v1 readers fail on v2 records with the new value.
- Beyond v2: loader warns on `schemaVersion > 2` but still reads recognized records with default-fallback for unknown fields. A record it can't read is named in a warning, and written back as it was.

### `baseline.json`

Path: `<package-root>/.swiftinfer/baseline.json`. Committed.

```json
{
  "schemaVersion": 1,
  "entries": [
    {
      "identityHash": "AB12CD34EF567890",
      "template": "round-trip",
      "scoreAtSnapshot": 75,
      "tier": "strong"
    }
  ]
}
```

| Field | Type | Notes |
|---|---|---|
| `schemaVersion` | Int | Current: `1`. No migrations yet. |
| `entries[].identityHash` | String | Same shape as `decisions.json`. |
| `entries[].template` | String | Template name. |
| `entries[].scoreAtSnapshot` | Int | Score at snapshot time. |
| `entries[].tier` | String | Tier at snapshot time. `drift` warns when it was below Strong and the suggestion is Strong now. |

The baseline is the input to `swift-infer drift`. Re-run `swift-infer discover --target <name> --update-baseline` to rewrite it; mutually exclusive with `--interactive`.

### `vocabulary.json`

Path: `<package-root>/.swiftinfer/vocabulary.json`. Or via `--vocabulary <path>` / `[discover].vocabularyPath` in config. All keys optional; missing keys default to empty arrays.

```json
{
  "inversePairs": [
    ["pickle", "unpickle"],
    ["render", "load"]
  ],
  "idempotenceVerbs": ["sanitizeXML", "rewritePath"],
  "commutativityVerbs": ["unionGraphs"],
  "antiCommutativityVerbs": ["concatenateOrdered"],
  "monotonicityVerbs": ["depth"],
  "inverseElementVerbs": ["mirror", "antipodal"],
  "markerPairs": [
    ["Pass", "Fail"]
  ],
  "markerSets": [
    { "name": "tristate", "values": ["Allowed", "Denied", "Pending"] }
  ]
}
```

| Key | Type | Used by |
|---|---|---|
| `inversePairs` | `[[String, String]]` | round-trip + inverse-pair name signal (each pair is `[forward, reverse]`) |
| `idempotenceVerbs` | `[String]` | idempotence name signal |
| `commutativityVerbs` | `[String]` | commutativity + associativity name signal (positive) |
| `antiCommutativityVerbs` | `[String]` | commutativity name signal (negative; `-30`) |
| `monotonicityVerbs` | `[String]` | monotonicity name signal |
| `inverseElementVerbs` | `[String]` | the inverse operation in a `Group` proposal (see [RefactorBridge](#refactorbridge-protocol-clusters)); adds to no score, so name two functions that undo each other under `inversePairs` |
| `markerPairs` | `[[String, String]]`, each pair `[positive, negative]`; `{ "positive": String, "negative": String }` is read too | M13 two-class equivalence-class detector |
| `markerSets` | `[{ "name": String, "values": [String] }]`; `markers` is read too, and counts where both are given | M13.2 N-class equivalence-class detector |

**Curated baselines.** The curated lists (e.g., the 11 inverse pairs in `RoundTripTemplate.curatedInversePairs`) take precedence over project vocabulary — repeating a curated entry is a no-op rather than a double-fire. Project vocabulary contributes the same weights as curated entries; only the rendered detail line differs (`Project-vocabulary inverse name pair: ...` vs. `Curated inverse name pair: ...`).

**Unknown keys** are silently ignored (forward compatibility).

**Entries of the wrong shape** are left out, each with a warning on stderr that names it, such as `ignoring entry 2 of markerPairs, which should look like ["Pass", "Fail"]`. The others count. A file that isn't valid JSON, or isn't an object, is ignored as a whole, with a warning.

### `config.toml`

Path: `<package-root>/.swiftinfer/config.toml`. Or via `--config <path>`. All keys optional.

```toml
[discover]
includePossible = true
vocabularyPath = "path/to/vocab.json"
```

| Section | Key | Type | Equivalent CLI flag |
|---|---|---|---|
| `[discover]` | `includePossible` | Bool | `--include-possible` / `--no-include-possible` |
| `[discover]` | `vocabularyPath` | String | `--vocabulary <path>` |

**Precedence.** CLI flag > config > built-in default. So `--no-include-possible` overrides `includePossible = true`.

**TOML subset supported:**

- Section headers (`[section]`)
- Bare-identifier keys (`[A-Za-z0-9_-]`)
- Booleans (`true` / `false`)
- Double-quoted strings with escapes (`\\`, `\"`, `\n`, `\t`)
- `#` line comments

**Not supported.** An entry that uses one of these is left out, with a stderr warning that names it, and the rest of the file counts:

- Numbers, dates, arrays, inline tables
- Dotted keys
- Multi-line strings, literal strings (single-quote)

So is the second of two entries with the same key. A section header that can't be read or comes twice, a line that is neither a header nor `key = value`, or a value with no end makes the tool ignore the whole file, with a warning.

Unknown sections and keys are silently ignored.

---

## Generated output layout

Generated files land under a **declared test target's** `Generated/` directory, resolved from
`Package.swift` — `Tests/DemoTests/Generated/` on a conventional package, `DemoTests/Generated/`
on one whose manifest relocates the target with `path:`. The tool never edits an existing file —
accepting a duplicate suggestion overwrites only files the tool itself wrote (PRD §16 #1).

**Why not `Tests/Generated/`, which is where these used to go:** a SwiftPM target is
`Tests/<Name>/`, so `Tests/Generated/` is inside no target on *any* package. A file written
there compiles on nothing, and neither `swift build --build-tests` nor `swift test` says a word
about it — so a reader who accepted nineteen suggestions and saw a green suite would conclude
the laws passed when nothing had built them (#414).

**When the manifest cannot decide.** Several test targets may depend on the scanned module —
that is the common case, not an exotic one — and the manifest narrows the candidates without
picking one. swift-infer takes `<Module>Tests` when it exists, and **always prints the
destination it chose plus any alternatives**. Pass `--output-dir` to decide explicitly. A
package with no test target, or no manifest at all, keeps the old `Tests/Generated/` path and
says on stderr that nothing will build it.

The tree below shows the conventional case; substitute your own test target's directory for
`Tests/DemoTests/`. An accepted stub's file is named for the suite type it declares — the
declaring type (if any), the function and the template in UpperCamelCase, then `Tests` — so
`Codec.encode`'s round trip is `CodecEncodeDecodeRoundTripTests.swift` declaring
`struct CodecEncodeDecodeRoundTripTests`. Stubs written before 2026-10-10 used underscores
(`Codec_encode_decode_round-trip.swift`); re-accepting one replaces it under the new name.

```
<package-root>/
├── Tests/DemoTests/Generated/SwiftInfer/
│   ├── idempotence/                  ← --interactive Accept (A)
│   │   └── NormalizeIdempotenceTests.swift
│   ├── round-trip/
│   │   └── EncodeDecodeRoundTripTests.swift
│   ├── commutativity/
│   │   └── UnionCommutativityTests.swift
│   ├── associativity/
│   │   └── CombineAssociativityTests.swift
│   ├── identity-element/
│   │   └── ConcatIdentityElementTests.swift
│   ├── inverse-pair/
│   │   └── MirrorInversePairTests.swift
│   ├── monotonicity/
│   │   └── LengthMonotonicityTests.swift
│   ├── invariant-preservation/
│   │   └── AdjustIsValidInvariantPreservationTests.swift
│   ├── count-invariance/
│   │   └── ReverseCountInvarianceTests.swift
│   ├── reduce-equivalence/
│   │   └── SumLeftRightReduceEquivalenceTests.swift
│   ├── equivalence-class/             ← M11 / M13 advisory
│   │   ├── EquivalenceClasses_isValidUsername.swift
│   │   └── EquivalenceClasses_classify_tristate.swift
│   └── consumer-producer-chain/       ← M16 advisory
│       └── validate_format.swift
└── Tests/DemoTests/Generated/SwiftInferRefactors/
    ├── Counter/
    │   ├── Semigroup.swift
    │   └── Monoid.swift
    └── BitSet/
        ├── Semilattice.swift
        └── SetAlgebra.swift
```

**File naming:**

| Template | File name |
|---|---|
| Single-function templates (`idempotence`, `monotonicity`, `invariant-preservation`) | `<funcName>.swift` |
| Pair templates (`round-trip`, `inverse-pair`) | `<forwardName>_<reverseName>.swift` |
| Binary-op templates (`commutativity`, `associativity`, `identity-element`) | `<funcName>.swift` |
| Reduce templates (`count-invariance`, `reduce-equivalence`) | `<funcName>.swift` |
| Equivalence-class advisory (two-class) | `EquivalenceClasses_<predicate>.swift` |
| Equivalence-class advisory (N-class) | `EquivalenceClasses_<predicate>_<markerSetName>.swift` |
| Consumer-producer chain advisory | `<consumerName>_<producerName>.swift` |
| Counterexample regression (any template) | `<callee>_regression_<hash8>.swift` |
| RefactorBridge conformance | `<protocolName>.swift` (under `<TypeName>/` subdirectory) |

**Header comments.** Every emitted file has a leading comment block that names the template, the suggestion's identity, and (for advisory shapes) the inferred provenance:

```swift
// Written by `swift-infer discover --interactive`; yours to edit.
// Template: round-trip
// Identity: AB12CD34EF567890
// Inferred domain: corpus uses encode(_:) output as decode(_:) input across 7 sites.
```

Counterexample-regression files include the hash prefix and the literal counterexample source for traceability:

```swift
// Auto-generated by `swift-infer convert-counterexample` — do not edit.
// Counterexample for: round-trip / encode
// Counterexample source: Document(text: "")
// SHA256 prefix: a1b2c3d4
```

**Imports the generated files use:**

```swift
import Testing
import PropertyLawKit
```

Plus `@testable import <YourModule>` if the test exercises non-public functions. The generated files do not include this import — the developer adds it (the tool can't know whether the function under test is `public` or not without the SemanticIndex deferred to v1.5+).

---

## Skip annotation syntax

```
// swiftinfer: skip <hash>
```

| Token | Rules |
|---|---|
| `//` | Standard Swift line comment. |
| `swiftinfer` | Case-insensitive (`SwiftInfer`, `SWIFTINFER` all work). |
| `:` | Required separator. Whitespace tolerated either side. |
| `skip` | Case-insensitive. |
| `<hash>` | 16-char hex, optional `0x` / `0X` prefix. Normalized to uppercase. Anything after the hash on the same line is ignored — append a free-text comment if you like. |

**Where the scanner looks:** every `.swift` file under `Sources/` and `Tests/` (the test directory is also walked so test-only suppressions work). Skip annotations are scanned in deterministic sorted-path order so the output is reproducible across machines.

**What it suppresses:** the *one* suggestion whose identity hash matches. Other suggestions on the same function (e.g. an `idempotence` suggestion and a `monotonicity` suggestion on the same getter) require separate skip annotations.

**Stacking.** Multiple skip lines in the same file are all honored. There is no `// swiftinfer: skip-all` form — the tool's conservative bias avoids global suppressions.

**Skip annotation vs. `decisions.json` rejection:**

| Skip annotation | `decisions.json` rejection |
|---|---|
| Lives in source, next to the function. | Lives in the audit log. |
| Survives `decisions.json` deletion. | Lost if the file is deleted or schema-migrated. |
| Right tool when reason is *intrinsic to the code*. | Right tool when reason is *stylistic / triage-time*. |
| Not visible to `swift-infer metrics` (no signal-weight breakdown). | Visible to metrics — feeds the rejection-rate numerator. |

---

## Suggestion identity hashes

Identity is the canonical input that produces a suggestion's `identityHash`. Per PRD §7.5:

```
identity = <templateID> | <canonical-signature-A> | <canonical-signature-B> | ...
```

For pair templates (round-trip, inverse-pair), the two signatures are sorted lexicographically before concatenation, so the hash is orientation-agnostic — `(encode, decode)` and `(decode, encode)` produce the same identity.

The hash is the first 16 characters of `SHA-256(identity)` in uppercase hex. The display format used by the renderer's `Suppress:` line is the same 16-char form; the `0x` prefix is optional in skip annotations.

Identity is **stable across tool versions** — an upgrade that adjusts signal weights does not invalidate existing `decisions.json` entries. Identity changes only when the canonical signature of the underlying function changes (e.g., parameter rename, signature refactor); in that case the decision needs to be re-triaged because the property is, in a real sense, a different property.

---

## Discover output format

### Default rendering

```
<N> suggestions.

[Suggestion]
Template: <templateName>
Score:    <score> (<tierLabel>)

Why suggested:
  ✓ <signal description>
  ✓ <signal description>
  ...

Why this might be wrong:
  ⚠ <caveat>
  ⚠ <caveat>
  ...

Generator: <generator description>
Sampling:  <sampling description>
Identity:  <16-char hash>
Suppress:  // swiftinfer: skip <16-char hash>

[Suggestion]
...
```

- Count header: `"0 suggestions."` for empty; `"1 suggestion."` for singular; `"N suggestions."` for plural.
- Block separator: double newline (`\n\n`).
- "Why this might be wrong" is always present; with no caveats, prints `"  ✓ no known caveats for this template"`.
- Identity and Suppress lines align to the same column (4 spaces after the colon).

### Stats-only rendering (`--stats-only`)

```
<N> suggestions across <M> templates.
  associativity:        2 (1 Strong, 1 Likely)
  commutativity:        9 (3 Strong, 4 Likely, 2 Possible)
  idempotence:         12 (8 Strong, 3 Likely, 1 Possible)
  monotonicity:         4 (2 Strong, 2 Likely)
  round-trip:          10 (7 Strong, 3 Likely)
```

- Templates sorted alphabetically.
- Tiers in `Strong / Likely / Possible / Advisory` order; empty tiers omitted.
- `.suppressed` excluded entirely (suppressed suggestions never reach the renderer).

### Metrics rendering (`swift-infer metrics`)

```
swift-infer metrics — calibration aggregate (PRD §17.2)

Decisions: <total> across <N> source[s]
  1. <path-1>
  2. <path-2>

Per-template adoption:
  note: <template> has fewer than 20 decisions; rates are advisory only.
  | Template               | Total | Accepted | Rejected | Skipped | Acceptance | Rejection | Suppression |
  |------------------------|------:|---------:|---------:|--------:|-----------:|----------:|------------:|
  | round-trip             |    25 |       21 |        2 |       2 |       84.0% |       8.0% |        8.0% |

Tier-mix at decision time:
  | Tier       | Total | Accepted | Acceptance |
  |------------|------:|---------:|-----------:|
  | Strong     |    42 |       38 |       90.5% |
  | Likely     |     5 |        3 |       60.0% |
```

- `acceptedAsConformance` counts as `Accepted`.
- Templates with < 20 decisions print an advisory-only note; rates still render.
- Retirement candidates (≥ 20 decisions, < 50% acceptance) print at the bottom under a `Retirement candidates (PRD §17.2):` heading.

---

For the design rationale behind tier thresholds, signal weights, and the calibration loop, see PRD §3.5 (conservative bias), §4 (scoring), §5 (templates), §7 (TestLifter), §13 (performance budgets), §16 (hard guarantees), and §17 (calibration). The PRD is the source of truth for *why*; this reference is the source of truth for *what*.
