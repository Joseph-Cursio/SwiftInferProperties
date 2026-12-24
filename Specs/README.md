# Specs: living documentation

What SwiftInferProperties does, written as Gherkin scenarios that run as tests, so the documentation can't quietly become wrong. Each scenario gives a suggestion's evidence, a source file or a test file, and says exactly what the tool makes of it.

**Status: executed by `swift test`.** Every scenario is a test case of the `InferSpecs` target, run against the package's public API. `make test-fast` runs them with the unit tests, and CI runs them on macOS and Linux in a step of their own. A file that doesn't parse fails the run, naming its file and line, rather than being left out.

## Running them

```
swift test --filter '^InferSpecs\.'      # the scenarios, and the tests of their steps
```

Use the toolchain `.swift-version` names, as for the rest of the package.

Each scenario's test case is named by its file, line and name, such as `tiers.feature:49 Signals weighing 75 in all make a Strong suggestion`; an outline's line is its example row's. A failure says which step failed and why, with the feature's rows beside the actual ones, and points at the step's line in the `.feature` file, so Xcode opens the feature there. A step no definition matches fails too, with the definition to write, and so does a scenario with no steps.

## Layout

```
Specs/
  README.md          this file
  STEPS.md           the step vocabulary: every phrase a feature may use, and what it does
  Features/
    scoring/
      tiers.feature  how signals add up to a score, which tier it gives, and which tiers are shown by default
    templates/
      idempotence.feature    which functions get an idempotence suggestion, and what raises, lowers or vetoes it
    testlifter/
      round_trip.feature     which test assertions TestLifter reads as a round trip
      preconditions.feature  what TestLifter infers from the values tests build a type with
    drift/
      warnings.feature       when `swift-infer drift` warns, and the line it prints
  InferSpecs/        the InferSpecs target: the step definitions, their own tests, and the tests that run every feature
```

These are the features [issue 743](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/743) asked for. The other templates, the other TestLifter detectors and `verify` have none yet.

The parser and runner are [SwiftGherkin](https://github.com/Joseph-Cursio/SwiftGherkin)'s, not Cucumber's: a package with no dependencies of its own, which only the `InferSpecs` target uses. It reads English keywords only, and its step phrases are a subset of Cucumber Expressions (STEPS.md says which). It is stricter than Cucumber wherever a slip would let a scenario pass having checked nothing: a scenario with no steps fails, an outline needs at least one example row, and a line under a Scenario, Background or Examples that looks like a step or keyword written wrongly (`then` in lower case, `Scenario` without its colon) is a parse error, not description.

## Reading a feature

- A `Rule:` groups the scenarios that show one rule.
- A comment says where the docs say otherwise, or what the scenarios leave out.
- `@undecided` marks a scenario that states what happens today, which may not be what should happen. Its comment says what the question is. It runs like any other.
- `@wip` marks a scenario that isn't expected to pass yet. Its failure is recorded as a known issue, and once it passes the test fails at the scenario's line, saying to take the tag off.

No scenario is `@wip`. Seven are `@undecided`:

- **Idempotence:** two of the PRD's counter-signals are never given, for a guard (-15) and for a result that isn't Equatable (veto).
- **Round trips:** two bindings compared by `#expect`, one binding for both calls, and an assertion with `try` in it aren't read.
- **Preconditions:** a call with a negative number is left out, so three calls with 5 and one with -5 read as "positive".
- **Drift:** a suggestion in the baseline as Likely that is now Strong gives no warning.

The features say what the tool does today. Why it does so is in the [PRD](../docs/SwiftInferProperties%20PRD%20v1.0.md) and `docs/design/`.
