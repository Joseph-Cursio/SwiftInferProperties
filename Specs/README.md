# Specs: living documentation

What SwiftInferProperties does, written as Gherkin scenarios that run as tests, so the documentation can't quietly become wrong. Each scenario gives a small package, a source file or a suggestion's evidence, and says exactly what the tool makes of it. [OUTCOMES.md](OUTCOMES.md) groups the features by what they let someone do, and says what is missing and what to work on next.

**Status: executed by `swift test`.** Every scenario is a test case of the `InferSpecs` target, run against the package's public API, or against the `swift-infer` built with it, run as a program. `make test-fast` runs them with the unit tests, and `make ci` runs them on macOS and Linux. Those tagged `@builds` have `swift-infer` build a package, which takes some 20 seconds each, so only `make batch3` runs them, and `make test` with it. A file that doesn't parse fails the run, naming its file and line, rather than being left out.

## Running them

```
swift test --filter '^InferSpecs\.(?!Building)'   # the scenarios, and the tests of their steps
swift test --filter 'BuildingFeatureMeasuredTests' # the scenarios that build a package: about 8 minutes
```

Use the toolchain `.swift-version` names, as for the rest of the package.

Each scenario's test case is named by its file, line and name, such as `tiers.feature:49 Signals weighing 75 in all make a Strong suggestion`; an outline's line is its example row's. A failure says which step failed and why, with the feature's rows beside the actual ones, and points at the step's line in the `.feature` file, so Xcode opens the feature there. A step no definition matches fails too, with the definition to write, and so does a scenario with no steps.

## Layout

```
Specs/
  README.md          this file
  OUTCOMES.md        what someone should be able to do, the features that serve it, and what is missing
  STEPS.md           the step vocabulary: every phrase a feature may use, and what it does
  Features/
    discover/          what `discover` lists, what it leaves out, and how a project changes that
    templates/         which functions get which rule, and what raises, lowers or vetoes it: a file for each kind of rule
    scoring/           how signals add up to a score, and which tier it gives
    testlifter/        what is read from a project's tests
    triage/            answering `discover --interactive`, and what an answer writes
    verify/            checking a rule against the code, now and later
    state/             rules about an app's state: reducers and view models
    drift/             when `swift-infer drift` warns
    counterexamples/   turning a failing value into a test
    conformances/      tests for the protocols a type already has, and the rules of Swift's own types
    project/           the index, the report, pages for DocC, and metrics
  InferSpecs/        the InferSpecs target: the step definitions, their own tests, and the tests that run every feature
```

`OutcomesPageTests` fails when a feature isn't on OUTCOMES.md, or when a scenario tagged `@wip` or `@undecided` has no link to its issue.

The parser and runner are [SwiftGherkin](https://github.com/Joseph-Cursio/SwiftGherkin)'s, not Cucumber's: a package with no dependencies of its own, which only the `InferSpecs` target uses. It reads English keywords only, and its step phrases are a subset of Cucumber Expressions (STEPS.md says which). It is stricter than Cucumber wherever a slip would let a scenario pass having checked nothing: a scenario with no steps fails, an outline needs at least one example row, and a line under a Scenario, Background or Examples that looks like a step or keyword written wrongly (`then` in lower case, `Scenario` without its colon) is a parse error, not description.

## Reading a feature

- A `Rule:` groups the scenarios that show one rule.
- A comment says where the docs say otherwise, or what the scenarios leave out.
- `@undecided` marks a scenario that states what happens today, which may not be what should happen. Its comment says what the question is. It runs like any other.
- `@wip` marks a scenario that isn't expected to pass yet. Its failure is recorded as a known issue, and once it passes the test fails at the scenario's line, saying to take the tag off.
- `@builds` marks a scenario whose command builds a package.

The comment above a `@wip` or `@undecided` tag links to the issue about it.

The features say what the tool does today. Why it does so is in the [PRD](../docs/SwiftInferProperties%20PRD%20v1.0.md) and `docs/design/`.
