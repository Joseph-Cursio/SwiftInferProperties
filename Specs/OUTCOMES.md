# Desired outcomes

What people should be able to do with `swift-infer`, the features that serve each outcome, and what is missing. **Two things matter most. The tool can destroy what people wrote: their earlier decisions, or a file that a function under test writes or deletes. And `verify`, which should settle whether a rule is true, can say that a false one holds.**

It is for a Swift developer who writes ordinary tests, with one example in each, and wants to know what else their code should be tested for. It doesn't assume that they know property tests, which try a rule such as "decoding what was encoded gives back the same value" on many made-up values. Authors of SwiftUI apps have an outcome of their own (8). Whoever tunes the scoring, with `census`, `corpus` and `survey-diff`, is served too, and has none here.

Each feature is listed once, under the outcome it mainly serves. A *gap* is something the docs promise that no scenario shows. A *mismatch* is something they promise that isn't so. *Not met* means that the project does what its docs say, or they say nothing, and it isn't enough. Most of it was found on 29 December 2026, by following the guides, trying small packages, and running the tool on [real projects](#how-this-was-measured). Issues with a number below 830 were open already, and not all were tried again.

Each suggestion has a rating: Strong, Likely or Possible, and most Possible ones are hidden. Five features have many scenarios for what should happen and doesn't yet, tagged `@wip`: the conformance that is written, what a doc comment counts for, functions that touch the world outside, checking a whole target, and checking rules about state.

**Wrong docs:** the [tutorial's sample](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/895) doesn't compile. The guide presents four of the 28 commands, the reference explains [about a quarter of the rules](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/889), and most of the README's links to other files lead nowhere.

## What to work on next

The most serious first, as judged from this page on 29 December 2026. The order is a suggestion.

1. **It can destroy what people wrote.** An interactive run replaces a decisions file that it can't read, such as one with a merge conflict in it, and every earlier decision is gone from it. Only a committed copy brings them back. `docc` and three other commands write over files without asking. And a function that writes or deletes files can be suggested, sometimes as Strong. Checking it with `verify`, or running the test that is written when it is accepted, then changes or deletes those files. *Decisions: medium, as five places write such a file. Overwriting: medium, and a decision first: what about a file that the tool wrote and you changed? Functions that write: a few names on a list are small, but the list is in SwiftEffectInference, so the version used here has to move too. Whether `verify` should run where it can't write is a decision.* Issues [833](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/833), [840](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/840), [842](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/842) and [841](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/841), outcomes 3, 5, 6, 10, 11 and 12.
2. **`verify` can say that a false rule holds.** When a suggestion pairs functions of two types, such as one type's `encode` with another's `decode`, it calls both on the first type, and so can test the wrong one. Its made-up text never has a backslash, a quotation mark or an accented letter in it, so a false rule about escaping text can "hold". And `verify --replay-only`, the check that it recommends for a build server, passes when it couldn't test a known bug again. *The first is a bug, medium. The second needs a decision first:* should values come from the characters and numbers in the code itself? *The third is small.* Issues [875](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/875), [876](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/876) and [880](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/880), outcome 6.
3. **Nobody can add the current version to a project the documented way.** The README's line gives version 1.63.0, from May, and asking for a newer one by its number is an error. The tutorial's sample then doesn't compile. *Medium, as it is in several places, though each change is small: give SwiftEffectInference a version tag, depend on that, and make a release. Then change the version of SwiftPropertyLaws in the guide and the tutorial, which the current tool can't be combined with. The tutorial also needs one import, and a new step 5, as its test rightly fails.* Issues [848](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/848) and [895](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/895), outcome 1.
4. **An accepted suggestion can stop the tests from building.** `discover --interactive` offers to write a protocol conformance, with answer `b`, and that file never imports the module it needs. The test for a round trip whose `decode` can throw doesn't compile, and neither does the one for a struct with a `UUID` and a `String` in it. *The import is small, and so is writing no test for a function that throws; the rest is medium.* Issues [836](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/836), [894](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/894) and [839](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/839), outcome 5.
5. **Ordinary app code is passed over.** A property written `= false`, without its type, is passed over by most rules. A view model marked `@MainActor`, or a reducer whose actions aren't `CaseIterable`, can't be checked. Nor can one that isn't `public`, which most app code isn't. In a trial app without these obstacles, all four planted bugs were found. *Three fixes, small to medium, and a decision:* how should code that isn't public be tested? Issues [868](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/868) and [873](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/873), outcome 8.

After these, the biggest question is whether the suggestions are worth reading. On five real projects about a quarter of those sampled were, [half of the Strong ones were false](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/896), and [only 49 of 991 could be checked at all](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/893).

## 1. I can get from the README to a first suggestion about my own code

- **Features:** none. The steps are in the docs, and a scenario can't follow them.
- **Works:** once the tool is built, `discover` needs no setup. It ran on eight real projects, an app of 285 files among them, in one to six seconds.
- **Mismatches:**
  - the README's line [installs a version from May](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/848), and the latest release can't be added by its version number.
  - the tutorial's sample [doesn't compile](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/895), and its rule is false for a text with a hyphen. With today's version the test that should pass fails. With the one that the tutorial installs it never runs.
- **Met when:** someone who has never written a property test gets a suggestion about their own code in one sitting, and can say what it means. Not measured.

## 2. I learn rules that my code should keep and I hadn't thought to test

- **Features:** [the list that `discover` prints](Features/discover/list.feature), and the rules in it:

  | About | Features |
  | --- | --- |
  | Two functions that undo each other | [round trips](Features/templates/round_trip.feature), [the ways they can be written](Features/templates/round_trip_shapes.feature), [Codable](Features/templates/codable.feature), [inverse pairs](Features/templates/inverse_pair.feature), [text put in its usual form](Features/templates/normal_form.feature) |
  | Doing it twice | [the same as once](Features/templates/idempotence.feature), [back to the start](Features/templates/undoes_itself.feature), [amounts that add up](Features/templates/adding_up.feature) |
  | Putting two values together | [order and grouping](Features/templates/order_and_grouping.feature), [what speaks for and against them](Features/templates/order_and_grouping_evidence.feature), [a neutral value](Features/templates/neutral_value.feature) |
  | One function's result | [it never crashes](Features/templates/never_crashes.feature), [what its name promises](Features/templates/names_that_promise.feature), [what its first lines say](Features/templates/read_from_code.feature), [larger in, larger out](Features/templates/monotonicity.feature), [comparing two values](Features/templates/comparing.feature), [a rule of your own](Features/templates/check_property.feature) |

- **Works:** in a small package written for it, all 19 suggestions shown were true or fair to ask. But only 10 of the 24 true rules planted there were shown, or 19 with `--include-possible`. In a package of functions that only look as if they keep a rule, 9 of 14 suggestions were false.
- **Mismatches, where a true rule is missed:**
  - a type's own text format loses its round trip [once the type is Codable](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/857), and so does one for an `Int`.
  - `static let empty = Tally(coins: 0)` [isn't seen as a neutral value](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/860), because its type isn't written out. Writing the type as `Self` helps only if the function is written with `Self` too.
  - a yes or no function of two values, such as `overlaps(_:_:)`, [gets no rule](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/855).
  - an enum's hand-written Codable code [gets no rule](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859) if it is in the enum's own body. In an extension it does.
  - the annotation that asks for [a rule of your own](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/898) doesn't compile.
- **Not met:**
  - `decode` that [returns an optional](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/858) isn't paired with `encode` unless a test does it, though that is as usual in Swift as throwing.
  - an [initializer](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859) such as `init(hex:)` isn't read in an extension or a class, and [an async function](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/845) that can't throw gets nothing.
  - `merging` and `adding`, the names that Swift's guidelines recommend, [suggest nothing](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/861).
- **Open question:** a function that makes a `Date` from a number, or a `UUID` from text, [is left out](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/844), as if it read the clock. Should it be?
- **Met when:** a developer looks through the list for their own project and finds a rule worth a test that they hadn't written. On five real projects, one reader judged 16 of 62 suggestions picked at random to be worth a test. Whether the project had one already wasn't checked.

## 3. I can tell what a suggestion claims, and whether it is worth my time

- **Features:** [how a score is made](Features/scoring/tiers.feature), [what a doc comment counts for](Features/templates/doc_comments.feature) and [functions that touch the world outside](Features/discover/side_effects.feature).
- **Works:** every suggestion says why it might be wrong as well as why it is made.
- **Mismatches:**
  - a comment that says a rule does *not* hold can [raise its score](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/849), up to Strong.
  - a range that a comment gives for an argument is [taken for the result's](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/850).
  - a function that can throw is suggested [even if it deletes files or reads the clock](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/841), and some [calls that the reference lists](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/843) are missed in any function.
  - when a function is left out, nothing says so, though the reference says that [the reason is shown](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/845).
  - one rule can be shown [twice, or with a reason that isn't true](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/854), and one suggestion advises [an annotation that doesn't exist](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/853).
- **Not met:**
  - some of the best-known kinds of suggestion [never state their rule in words](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/892). "Idempotence" and "commutativity" are left for the reader to look up.
  - some names [give a false rule a high score](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851): adding a number to a list, transposing in place, joining texts.
  - the top tier is [the least reliable](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/896): 7 of 15 Strong suggestions were false.
  - nothing says [that suggestions were hidden](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/845).
  - a function that reads the clock or prints through [another type's function](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/899) is still suggested.
- **Open questions:** five small ones about [single rules](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/856), and whether unrelated functions [should be paired by their types](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/759).
- **Met when:** someone new to property tests reads ten suggestions and can say what each claims and whether it is true, without looking anything up. Not measured.

## 4. The tests I already have lead me to stronger ones

- **Features:** [round trips](Features/testlifter/round_trip.feature), [the other rules read from tests](Features/testlifter/other_rules.feature), [what a test does to a score](Features/testlifter/evidence.feature), [limits on the values](Features/testlifter/preconditions.feature) and [notes about how tests are grouped](Features/testlifter/advice.feature).
- **Works:** the rules read from tests are the same for XCTest and Swift Testing, and a test that says the opposite never counted in favour.
- **Mismatches:**
  - a test of one type's function [counts for every function of that name](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/863).
  - a test that order matters lowers [the wrong rule](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/862), and the one it speaks against stays at the top.
  - a rule read from a test can [leave out an argument](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/864), so it isn't what was tested.
  - the notes have [several smaller mistakes](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/867), such as a generator of the wrong type, and no note for Swift Testing's usual names, such as `validShort`.
  - some usual ways to write a test [aren't read, and nothing says so](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/866), among them a method called on its own result, and one form that the reference shows.
- **Open questions:** [how much a single test should count](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/865), for a rule and against it, and [a negative number](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/820) in a test's values.
- **Met when:** on a project with 50 ordinary tests or more, some suggestions worth having come from the tests, and each names its test.

## 5. A suggestion I accept becomes a test that runs

- **Features:** [the test that is written](Features/triage/written_test.feature), [the conformance that is written](Features/triage/conformance.feature), [tests for the protocols a type already has](Features/conformances/suites.feature) and [code that makes up values](Features/conformances/generators.feature).
- **Works:** in one package, 22 of 23 accepted tests compiled as they were written. The file goes into a real test target, and the command prints where.
- **Mismatches:**
  - a conformance [doesn't compile](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/836), and once repaired nothing checks its rules.
  - some accepted tests [don't compile](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/839), such as [a round trip whose `decode` can throw](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/894), and [others fail on correct code](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/852).
  - a function that deletes files is still suggested if it can throw, and running its test [deletes them](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/841).
  - the prompt [says too little, or the wrong thing](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/837), about what an answer will write.
  - tests for existing protocols need [a module that the documented version doesn't have](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/848), and nothing says where it comes from.
  - two commands pass over types that the reference says they write code for, without a word: [`scaffold`](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/888) and, for `CaseIterable`, `Identifiable` and `RawRepresentable`, [`scaffold-kit-suites`](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/901).
- **Not met:** a Codable type that loses a property [passes its test with only a warning](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/897).
- **Open question:** should an accepted suggestion that gets [no test](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/838) be recorded as accepted?
- **Also open:** tests that lose [half their useful values](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/768), a test that needs [Swift Testing 6.3](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/763), and an enum that is [slow to compile](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/761).
- **Gap:** no scenario builds an accepted test. The scenarios show its text only.
- **Met when:** on several real packages, everything accepted compiles untouched, and `swift test` names each test. Not measured.

## 6. I can find out whether my code keeps a rule, and trust the answer

- **Features:** [checking one rule](Features/verify/one_rule.feature), [checking a whole target](Features/verify/whole_target.feature) with `prove-then-show`, and [looking up the rules of Swift's own types](Features/conformances/standard_library.feature).
- **Works:** in the small packages most planted bugs were found, each with a value that shows it, and no true rule was said to fail. The report of the whole-target check lists what couldn't be tested apart from what passed.
- **Mismatches:**
  - for a pair of functions from two types it can [run a different function](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/875) from the one suggested, and say that the rule holds.
  - it [can't test anything](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/879) in a package with no library product, such as the tutorial's.
  - a round trip through [an initializer](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/877) never compiles, and with Swift 6.4 the [compiler's message is lost](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/878).
  - an encoder and decoder kept in an enum with no cases, the usual home for them, [are skipped](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/880) by the whole-target check. The check that `verify` recommends for a build server then passes with a known bug still there.
  - a rule about a function that can throw [can't be tested](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/894) here. Of the usual ones, accepting it gives a working test only for the rule that no input crashes the function.
  - a type that is `Comparable`, or made `Equatable` in another file, [counts as having no `==`](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/890), so its Codable rule is never tested.
  - the whole-target report [counts what it couldn't test](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/881), and can take in other targets.
- **Not met:**
  - the values that break a rule [may never be made](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/876), and nothing says so. [Impossible values](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/758) are made too: on the real projects, three of the four rules said to fail did so on values that the program can never hold.
  - checking a function runs it thousands of times, [whatever it does to your files](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/842).
  - on five real projects [49 of 991 suggestions got an answer](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/893). Just over half of the rest needed a way to make values, which has to go into the code that ships. For a quarter the tool has no code to run the rule.
- **Met when:** for every "holds", planting a mistake that breaks the rule makes it "fails". Today it doesn't for text with a backslash.

## 7. When a rule fails, I can see why and keep that case as a test

- **Features:** [turning a failing value into a test](Features/counterexamples/keep_as_test.feature).
- **Works:** `verify` writes a failing value as a test, and finds the same value on the next run. It cuts a number down to a small one, but leaves a text as it was found. The file says that nothing compiles it where it is.
- **Mismatch:** for the rule about a neutral value, the test [doesn't compile](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/887), even for the example in `--help`.
- **Open question:** for a rule about two values, what [`--type`](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/887) should mean.
- **Gap:** no scenario runs a test that was kept, to show that it fails before the fix and passes after it.
- **Met when:** someone goes from a failure to a test in their own test target, fixes the code, and sees the test pass.

## 8. My app's state stays right, whatever people do and in whatever order

- **Features:** [what counts as state](Features/state/what_it_finds.feature), [the rules suggested about it](Features/state/rules.feature), [deciding on them](Features/state/deciding.feature) and [checking them](Features/state/checking.feature).
- **Works:** in a trial app written the way the tool needs, it found all four planted bugs, and none of those four rules failed on the correct copy. But two wrong guesses, that a sheet or an alert is open exactly when something is selected, were reported as broken in both copies.
- **Mismatches:**
  - a property without a written type [is passed over by most rules](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/868), and the second of two reducers over one state gets none.
  - a view model on the main actor, or a reducer whose actions aren't `CaseIterable`, [can't be checked](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/873).
  - an identity can't be [pasted as it is printed](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/869), and reducers of the same name in two modules [share one decision](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/757).
- **Not met:**
  - a reducer or view model that isn't public [isn't tested](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/873), though the reason is given, and neither can be tested in a package with [no library product](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/879).
  - a broken rule is reported [without the actions that broke it](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/874). Showing them won't be enough for a view model: the tool shortens the list of actions, and what is left can [break the rule for another reason](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/751).
  - some of the rules offered are [guesses from names](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/871) that don't belong together: 2 of 14 in the trial app, and more where the state has several flags and optionals.
- **Open questions:** whether to ask about [rules already decided, or hidden](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/872), and whether an accepted rule [should get a test](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/838).
- **Gap:** no scenario checks a reducer written with the Composable Architecture.
- **Met when:** the author of a real app runs it on their own view models, unchanged, and gets an answer for each rule. Not measured.

## 9. As my code changes, I hear when a rule stops holding or new code could use one

- **Features:** [new suggestions](Features/drift/warnings.feature), [checking accepted rules again](Features/verify/later.feature) and [new rules about state](Features/state/drift.feature).
- **Works:** `drift` is quiet after a move, a reformatting or a decision, and warns about a new Strong suggestion. It never fails a build, as promised.
- **Mismatches:**
  - in a fresh checkout, `accept-check` calls a rule [obsolete when a change plainly breaks it](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/882).
  - `drift-interaction` [can never warn](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/870), and says that there is no drift.
  - an accepted rule about a view model [is never checked again](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/873).
- **Not met:** all targets [share one baseline](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/891), so updating it for one makes `drift` warn about the others.
- **Open questions:** should the commands that check again [be able to fail a build](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/882), and should `drift` warn when [a Likely suggestion becomes Strong](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/818)?
- **Met when:** a pull request that breaks an accepted rule is stopped or marked, naming the rule and a value that breaks it.

## 10. It learns my project's words, and doesn't ask me twice

- **Features:** [settings and names](Features/discover/settings.feature), [comments that hide a suggestion](Features/discover/skip_comments.feature), [answering the questions](Features/triage/deciding.feature) and [the file of decisions](Features/triage/decisions_file.feature).
- **Works:** a suggestion keeps its number when the function moves or its body changes, so decisions last.
- **Mismatches:**
  - a decisions file that can't be read [is replaced](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/833), and Ctrl+C [loses the answers so far](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/834), though the guide says that they stay.
  - "skip for now" [is for ever](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/835), and `discover` goes on listing what was rejected.
  - a comment that hides a suggestion [does nothing](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/846) in the tests (unless the suggestion was read from one), in another target, after code, with a capital letter, or with a comma after the number.
  - the guide's example of a file of names [is refused whole](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/847).
  - functions in two nested types of the same name, such as `Page.Title` and `Author.Title`, [share one answer](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/900), one comment and one test.
- **Met when:** someone decides on every suggestion, comes back a month later, and sees only what is new.

## 11. I can see, and publish, which rules my project keeps

- **Features:** [the index and its queries](Features/project/index_and_query.feature), [the report](Features/project/report.feature), [pages for DocC](Features/project/docc.feature), [types that could share code](Features/project/shared_shapes.feature) and [which kinds of rule prove useful](Features/project/metrics.feature).
- **Works:** `docc` publishes only rules that passed, and leaves one out once its function's own code has changed.
- **Mismatches:**
  - `docc` [replaces a page that someone wrote](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/840), and the page of a nested type [isn't published](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/884).
  - a rule that `verify` proved [isn't counted as Verified](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/885).
  - `metrics` [succeeds with a file that isn't there](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/886).
- **Not met:**
  - the report still counts rules of [functions that have changed or gone](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/885).
  - `docc` still publishes a rule when [a function that its function calls](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/902) has changed.
  - a mistyped path or tier [reads as "no rules"](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/886).
- **Met when:** a colleague reads the report or the pages, and each rule in them is true of today's code.

## 12. It leaves my code and my Mac as they were

- **Features:** none of its own. The scenarios on [the list](Features/discover/list.feature) show that looking changes nothing, and others that a dry run writes nothing.
- **Works:** source files and tests were unchanged, byte for byte, after `discover`, `verify`, a whole-target check and `accept-check`. No command sends code anywhere: that comes from reading the source, and unit tests hold it for `discover`. Checking rules downloads the packages that it builds with.
- **Not met:**
  - each rule checked with `verify` leaves [some 350 MB in the project](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/883), which the usual `.gitignore` doesn't cover, so `git add -A` takes it.
  - runs at the same time [wait for each other](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/744) while each reads its Package.swift, in different projects too.
- **Mismatch:** `docc`, `scaffold`, `scaffold-kit-suites` and answer `b` of `discover --interactive` [write over files](https://github.com/Joseph-Cursio/SwiftInferProperties/issues/840) that were there, without asking.
- **Gap:** no scenario shows what is left behind, or how to stop using the tool.
- **Met when:** after a day of use, `git status` shows only files that someone asked for.

## How this was measured

- **Real projects,** as they were on 29 December 2026: BigInt, swift-algorithms, Yams, SwiftSoup and isowords. `discover` ran on all of each, and on ZIPFoundation, SwiftDate and CodableCSV for its time only. `prove-then-show` ran on one target of each. One reader judged 62 suggestions picked at random, and all 15 Strong ones.
- **Small packages** with planted bugs, true rules and rules that only look true.
- **The guides:** the README, the tutorial and the guide, step by step, with the version that they install and with today's.
- **Where:** on a Mac with Swift 6.4.4. `make ci` runs the scenarios on Linux as well, but not those that build a package.
- **Not tried:** an outside developer. Every judgement of what is useful comes from these trials.
