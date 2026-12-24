# Step vocabulary

The phrases the feature files in `Features/` may use, what each one means to a reader, and what its step definition does. Keep the list small: a new phrase belongs here only when no existing one can say it. Steps describe what a user sees (a suggestion, its signals, its tier), never how the tool is built.

The step definitions are in `InferSpecs/InferSteps.swift` and its extensions (`InferSteps+Idempotence.swift`, `InferSteps+TestLifter.swift` and `InferSteps+Drift.swift`), exactly the phrases below, and the state a scenario builds up is in `InferSpecs/InferWorld.swift`. `InferSpecs/InferStepsTests.swift` and its extensions run each step against a scenario that says something false, so a check that stopped checking would fail there. The steps use only the package's public API, with no `@testable import`. Each scenario gets a world of its own, so scenarios run in parallel.

A phrase is literal text with four parameters: `{int}`, `{float}`, `{word}` (anything up to whitespace) and `{string}` (in double or single quotes, which the value leaves out). That is SwiftGherkin's subset of Cucumber Expressions: `(s)` and `/` are literal, not optional text or alternatives, and `\{` stands for a brace. A phrase matches a step's whole text, whatever its keyword. A step two phrases match fails as ambiguous.

## Steps the features use now

### Given

A scenario has at most one described suggestion, one Swift file and one test file. A second of any of them fails the step.

| Phrase | Means | Step definition |
|---|---|---|
| `Given a suggestion with these signals:` and a table with a `signal` and a `weight` column | The signals a suggestion was given, in order. **signal** is a `Signal.Kind`, its words apart: `exact name match` is `exactNameMatch`. A name that isn't one fails. **weight** is a whole number, such as `+40` or `-15`, or `veto`. The weights are the scenario's own: this step doesn't check that a template gives a signal that weight. `Then the signals behind {string} are:` does. | `Score(signals:)`, with a `Signal` for each row. `veto` is `Signal.vetoWeight`. |
| `Given a suggestion whose signals weigh {int} in all` | Only the total matters, so the signals aren't named. None is a veto. | `Score(signals:)`, with one signal of that weight. |
| `Given the Swift file:` and a doc string | A project's one source file. Code that doesn't parse fails, since the tool would read less than the scenario shows. | Kept for the later steps. The commands find it as `Sources/Demo/Demo.swift`, in a package of the scenario's own. |
| `Given the project's vocabulary has the idempotence verb {string}` | A verb the project adds to the curated ones. | `Vocabulary(idempotenceVerbs:)`, passed to `TemplateRegistry.discover`. The drift steps don't use it. |
| `Given the test file:` and a doc string | A project's one test file. Code that doesn't parse fails, and so does a file TestLifter sees no test in. | `TestLifter.discover(in:)`, on the test target of the scenario's package. |
| ``Given `swift-infer discover --update-baseline` has run`` | The baseline holds what `discover` shows by default for the Swift file as it is at this step. | `SwiftInferCommand.Discover.run`, with `updateBaseline`. |
| `Given the idempotence suggestion for {string} was {word}` | Someone decided on it. The word is a `Decision`: `accepted`, `acceptedAsConformance`, `rejected` or `skipped`. The function must have an idempotence suggestion. | One `DecisionRecord` in `.swiftinfer/decisions.json`, written by `DecisionsLoader`. |

### When

| Phrase | Means | Step definition |
|---|---|---|
| `When the Swift file is changed to:` and a doc string | The whole file, as it now is. There must be one to change. | Replaces what `Given the Swift file:` gave. |

### Then

| Phrase | Means | Step definition |
|---|---|---|
| `Then it scores {int}` | The suggestion's score, which a veto doesn't change. | `Score.total`. |
| `Then its tier is {word}, shown by default: {word}` | The tier, as `discover` names it, and `yes` or `no`: whether that tier is shown without `--include-possible`. | `Score.tierLabel` and `Score.isVisibleByDefault`. |
| `Then these are all the tiers, in any order:` and a table with a `tier` and a `shown by default` column | Every tier there is. One left out fails. It needs no suggestion. | `label` and `isVisibleByDefault` of each of `Tier.allCases`. |
| `Then these functions get an idempotence suggestion:` and a table with a `function`, a `score` and a `tier` column | Every function of the Swift file with one, in the order of the file, and no other. Possible ones are listed too, though `discover` shows them only with `--include-possible`. **function** is as `discover` prints it. | `FunctionScanner.scanCorpus`, then `TemplateRegistry.discover`: the `idempotence` suggestions whose tier isn't Suppressed. |
| `Then no function gets an idempotence suggestion` | None, at any tier but Suppressed. A file with no function in it fails. | The same. |
| `Then the signals behind {string} are:` and a table with a `signal` and a `weight` column | Why that function's idempotence suggestion scores what it does, in order. A name two suggestions share fails. | `Score.signals`, written as in `Given a suggestion with these signals:`. |
| `Then TestLifter reads these round trips:` and a table with a `test`, a `forward` and a `backward` column | Every round trip `backward(forward(x)) == x` read from the test file, in order, with the test it is in. | The `.roundTrip` patterns of `TestLifter.Artifacts.liftedSuggestions`. |
| `Then TestLifter reads no round trip` | None in the whole test file. | The same. |
| `Then TestLifter infers these preconditions of {word}:` and a table with an `argument`, a `precondition`, a `sites` and a `suggested generator` column | Every precondition of the type's arguments, by label. **argument** is the label, or the position from 0. **sites** is how many calls it was read from. The words under **precondition** are the steps' own; the generator is the tool's. | `MockGeneratorSynthesizer.synthesize`: the `preconditionHints` of the generator it makes. |
| `Then TestLifter infers no precondition of {word}` | None, whether there is no generator or one with nothing to say. A type the test file never constructs fails. | The same. |
| ``Then `swift-infer drift` warns:`` and a doc string | Everything it prints as a diagnostic, a line each, with paths from the package's root, and then how many warnings there were. | `SwiftInferCommand.Drift.run`. |
| ``Then `swift-infer drift` warns of nothing`` | It prints no diagnostic, and `No drift detected.` | The same. |

### Tags

| Tag | Means |
|---|---|
| `@undecided` | The scenario states what happens today, which may not be what should happen. Its comment says what the question is. It runs like any other scenario, and its test case's name ends in `[@undecided]`. |
| `@wip` | The scenario isn't expected to pass yet. Its failure is recorded as a known issue, and once it passes the test fails at the scenario's line, saying to take the tag off. |

Any other tag is a note for the reader, and changes nothing.
