# Step vocabulary

The phrases the feature files in `Features/` may use, what each one means to a reader, and what its step definition does. Keep the list small: a new phrase belongs here only when no existing one can say it. Steps describe what a user sees (a suggestion, its signals, its tier), never how the tool is built.

The step definitions are in `InferSpecs/InferSteps.swift` and its extensions (`InferSteps+Idempotence.swift`, `InferSteps+TestLifter.swift`, `InferSteps+Drift.swift` and `InferSteps+Commands.swift`), exactly the phrases below, and the state a scenario builds up is in `InferSpecs/InferWorld.swift`. `InferSpecs/InferStepsTests.swift` and its extensions run each step against a scenario that says something false, so a check that stopped checking would fail there. The steps use only the package's public API, with no `@testable import`, or run the `swift-infer` built with them as a program of its own (`BuiltTool.swift`), as a user does. Each scenario gets a world of its own, so scenarios run in parallel.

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
| `Given the file {string}:` and a doc string | Any other file of the package, by its path from the root: a second source file, a `Package.swift` in place of the usual one, a settings file. A path outside the package fails, and so does the path of the Swift file or the test file, a second file at the same path, or Swift code that doesn't parse. | Written into the scenario's package. |
| `Given the test file:` and a doc string | A project's one test file. Code that doesn't parse fails, and so does a file TestLifter sees no test in. | `TestLifter.discover(in:)`, on the test target of the scenario's package. |
| ``Given `swift-infer discover --update-baseline` has run`` | The baseline holds what `discover` shows by default for the Swift file as it is at this step. | `SwiftInferCommand.Discover.run`, with `updateBaseline`. |
| `Given the idempotence suggestion for {string} was {word}` | Someone decided on it. The word is a `Decision`: `accepted`, `acceptedAsConformance`, `rejected` or `skipped`. The function must have an idempotence suggestion. | One `DecisionRecord` in `.swiftinfer/decisions.json`, written by `DecisionsLoader`. |

### When

| Phrase | Means | Step definition |
|---|---|---|
| `When the Swift file is changed to:` and a doc string | The whole file, as it now is. There must be one to change. | Replaces what `Given the Swift file:` gave. |
| `When the file {string} is changed to:` and a doc string | The whole of a file the scenario gave or a command wrote, as it now is. There must be one to change. | Written over the file. |
| `When I run {string}` | A command, as typed in the package's root. It must start with `swift-infer`, and is split at the spaces, with no shell and no quoting. A path outside the package fails. Its input is empty. | `BuiltTool.run`: the `swift-infer` built with the specs. A crash fails the step, and an exit status doesn't. |
| `When I run {string} and answer {string}` | The same, for a command that asks: `"a, n"` types `a` and then `n`, a line each, and then the input ends. | The same, with those lines to read. |

### Then

| Phrase | Means | Step definition |
|---|---|---|
| `Then it scores {int}` | The suggestion's score, which a veto doesn't change. | `Score.total`. |
| `Then its tier is {word}, shown by default: {word}` | The tier, as `discover` names it, and `yes` or `no`: whether that tier is shown without `--include-possible`. | `Score.tierLabel` and `Score.isVisibleByDefault`. |
| `Then these are all the tiers, in any order:` and a table with a `tier` and a `shown by default` column | Every tier there is. One left out fails. It needs no suggestion. | `label` and `isVisibleByDefault` of each of `Tier.allCases`. |
| `Then these functions get an idempotence suggestion:` and a table with a `function`, a `score` and a `tier` column | Every function of the Swift file with one, in the order of the file, and no other. Possible ones are listed too, though `discover` shows them only with `--include-possible`. So is one whose results can't be compared, which `discover` leaves out after this: use `When I run {string}` for that. **function** is as `discover` prints it. | `FunctionScanner.scanCorpus`, then `TemplateRegistry.discover`: the `idempotence` suggestions whose tier isn't Suppressed. |
| `Then no function gets an idempotence suggestion` | None, at any tier but Suppressed. A file with no function in it fails. | The same. |
| `Then the signals behind {string} are:` and a table with a `signal` and a `weight` column | Why that function's idempotence suggestion scores what it does, in order. A name two suggestions share fails. | `Score.signals`, written as in `Given a suggestion with these signals:`. |
| `Then TestLifter reads these round trips:` and a table with a `test`, a `forward` and a `backward` column | Every round trip `backward(forward(x)) == x` read from the test file, in order, with the test it is in. | The `.roundTrip` patterns of `TestLifter.Artifacts.liftedSuggestions`. |
| `Then TestLifter reads no round trip` | None in the whole test file. | The same. |
| `Then TestLifter infers these preconditions of {word}:` and a table with an `argument`, a `precondition`, a `sites` and a `suggested generator` column | Every precondition of the type's arguments, by label. **argument** is the label, or the position from 0. **sites** is how many calls it was read from. The words under **precondition** are the steps' own; the generator is the tool's. | `MockGeneratorSynthesizer.synthesize`: the `preconditionHints` of the generator it makes. |
| `Then TestLifter infers no precondition of {word}` | None, whether there is no generator or one with nothing to say. A type the test file never constructs fails. | The same. |
| ``Then `swift-infer drift` warns:`` and a doc string | Everything it prints as a diagnostic, a line each, with paths from the package's root, and then how many warnings there were. | `SwiftInferCommand.Drift.run`. |
| ``Then `swift-infer drift` warns of nothing`` | It prints no diagnostic, and `No drift detected.` | The same. |

These are about the last command run with `When I run`. Paths in what it printed start at the package's root.

| Phrase | Means | Step definition |
|---|---|---|
| `Then it exits with {int}` | Its exit status. | The process's. |
| `Then it fails` | Its exit status is any but 0. For a failure whose status the docs don't give. | The same. |
| `Then it suggests:` and a table with a `rule`, a `functions`, a `score` and a `tier` column | Every suggestion it printed, in order, and no other. The columns are in that order, and all but `rule` can be left out. **rule** is the suggestion's `Template:`, and **functions** the functions it lists with their places, such as `encode(_:), decode(_:)`. It is empty when it lists none, as for a rule read only from a test: its reasons then say which test. A command that failed, a suggestion that can't be read, or one of a rule about state fails the step. | The `[Suggestion]` blocks of its standard output. |
| `Then it suggests nothing` | It said that there are no suggestions, printed none, of a rule about state either, and succeeded. | The same, and the line that counts them. |
| `Then the reasons for the {word} of {string} are:` and a doc string | Every line under `Why suggested:` that isn't one of the functions, in order. The word is the rule, and the string the functions, as in the table. Two suggestions of that rule for them fail. | The same. |
| `Then the doubts about the {word} of {string} include {string}` | One line under `Why this might be wrong:` has these words. | The same. |
| `Then the identity of the {word} of {string} is {word}` | The code after `Identity:`, without its `0x`. | The same. |
| `Then the decisions in {string} are:` and a table with a `rule` and a `decision` column | Every decision in the file, in order. | The `records` of the JSON file: `template` or `family`, and `decision`. |
| `Then it says {string}`, or `Then it says:` and a doc string | It printed these words, or these lines together, on standard output or standard error. | Contained in one or the other, joined. |
| `Then it prints:` and a doc string | All it printed on standard output, but for empty lines at the start and the end. | The whole of it. |
| `Then it doesn't say {string}` | It printed something, but not these words. | The same as `it says`. |
| `Then it changes these files:` and a table with a `file` and a `change` column | Every file of the package the command changed, in the order of their paths, and no other. **change** is `new`, `changed` or `gone`. Anything in a `.build` folder is left out. | The package's files, read before and after. |
| `Then it changes no file` | None is new, changed or gone. | The same. |
| `Then the file {string} has:` and a doc string | These lines are in the file, as the command left it. | Contained in it. |
| `Then the file {string} doesn't have {string}` | The file is there, and these words aren't in it. | The same. |
| `Then running it again prints the same` | The same command with the same input gives the same standard output and standard error. | Runs it once more. |

### Tags

| Tag | Means |
|---|---|
| `@undecided` | The scenario states what happens today, which may not be what should happen. Its comment says what the question is. It runs like any other scenario, and its test case's name ends in `[@undecided]`. |
| `@wip` | The scenario isn't expected to pass yet. Its failure is recorded as a known issue, and once it passes the test fails at the scenario's line, saying to take the tag off. |
| `@builds` | The command has a package built, which takes tens of seconds. `make test-fast` leaves the scenario out, and `BuildingFeatureMeasuredTests` runs it, in a batch of `make test`. |

Any other tag is a note for the reader, and changes nothing.
