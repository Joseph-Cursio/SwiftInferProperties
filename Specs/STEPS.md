# Step vocabulary

The phrases the feature files in `Features/` may use, what each one means to a reader, and what its step definition does. Keep the list small: a new phrase belongs here only when no existing one can say it. Steps describe what a user sees (a suggestion, its signals, its tier), never how the tool is built.

The step definitions are in `InferSpecs/InferSteps.swift`, exactly the phrases below, and the state a scenario builds up is in `InferSpecs/InferWorld.swift`. `InferSpecs/InferStepsTests.swift` runs each step against a scenario that says something false, so a check that stopped checking would fail there. The steps use only the library's public API, with a plain `import SwiftInferCore`. Each scenario gets a world of its own, so scenarios run in parallel.

A phrase is literal text with four parameters: `{int}`, `{float}`, `{word}` (anything up to whitespace) and `{string}` (in double or single quotes, which the value leaves out). That is SwiftGherkin's subset of Cucumber Expressions: `(s)` and `/` are literal, not optional text or alternatives, and `\{` stands for a brace. A phrase matches a step's whole text, whatever its keyword. A step two phrases match fails as ambiguous.

## Steps the features use now

### Given

A scenario has one suggestion. A second fails the step.

| Phrase | Means | Step definition |
|---|---|---|
| `Given a suggestion with these signals:` and a table with a `signal` and a `weight` column | The signals a suggestion was given, in order. **signal** is a `Signal.Kind`, its words apart: `exact name match` is `exactNameMatch`. A name that isn't one fails. **weight** is a whole number, such as `+40` or `-15`, or `veto`. The weights are the scenario's own: no step checks that a template gives a signal that weight. | `Score(signals:)`, with a `Signal` for each row. `veto` is `Signal.vetoWeight`. |
| `Given a suggestion whose signals weigh {int} in all` | Only the total matters, so the signals aren't named. None is a veto. | `Score(signals:)`, with one signal of that weight. |

### Then

| Phrase | Means | Step definition |
|---|---|---|
| `Then it scores {int}` | The suggestion's score, which a veto doesn't change. | `Score.total`. |
| `Then its tier is {word}, shown by default: {word}` | The tier, as `discover` names it, and `yes` or `no`: whether that tier is shown without `--include-possible`. | `Score.tierLabel` and `Score.isVisibleByDefault`. |
| `Then these are all the tiers, in any order:` and a table with a `tier` and a `shown by default` column | Every tier there is. One left out fails. It needs no suggestion. | `label` and `isVisibleByDefault` of each of `Tier.allCases`. |

### Tags

| Tag | Means |
|---|---|
| `@undecided` | The scenario states what happens today, which may not be what should happen. Its comment says what the question is. It runs like any other scenario, and its test case's name ends in `[@undecided]`. |
| `@wip` | The scenario isn't expected to pass yet. Its failure is recorded as a known issue, and once it passes the test fails at the scenario's line, saying to take the tag off. |

Any other tag is a note for the reader, and changes nothing.
