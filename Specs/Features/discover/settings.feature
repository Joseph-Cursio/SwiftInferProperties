Feature: A project's settings change what discover suggests
  Much of a suggestion's score comes from names, and every project has names of its own. The folder .swiftinfer, beside
  Package.swift, can hold a list of them, vocabulary.json, and the options you would otherwise type each time,
  config.toml.

  # A project's own verb for "doing it twice is the same as once" is in templates/idempotence.feature.
  # Reading tests from another folder, with `--test-dir`, is in testlifter/evidence.feature.

  Rule: A name in vocabulary.json counts as much as one the tool knows

    Scenario: A pair of names for writing and reading back gets a round trip
      The tool knows neither of these pairs. The project lists one of them.

      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "inversePairs": [["pickle", "unpickle"]] }
        """
      And the Swift file:
        """swift
        public func pickle(_ text: String) -> String { text.uppercased() }
        public func unpickle(_ text: String) -> String { text.lowercased() }

        public func stash(_ text: String) -> String { text.uppercased() }
        public func unstash(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions                | score | tier   |
        | round-trip | pickle(_:), unpickle(_:) | 70    | Likely |
      And the reasons for the round-trip of "pickle(_:), unpickle(_:)" are:
        """
        Type-symmetry signature: String -> String ↔ String -> String (+30)
        Project-vocabulary inverse name pair: pickle/unpickle (+40)
        """

    Scenario: A verb for putting two things together gets the two rules about order
      `commutativity` says that `f(a, b)` is `f(b, a)`. `associativity` says that with three things it doesn't matter
      which two are joined first.

      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "commutativityVerbs": ["overlay"] }
        """
      And the Swift file:
        """swift
        public func overlay(_ one: Set<Int>, _ two: Set<Int>) -> Set<Int> { one.symmetricDifference(two) }
        public func blend(_ one: Set<Int>, _ two: Set<Int>) -> Set<Int> { one.symmetricDifference(two) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions     | score | tier   |
        | commutativity | overlay(_:_:) | 70    | Likely |
        | associativity | overlay(_:_:) | 70    | Likely |

    Scenario: A verb listed as minding the order takes 30 off commutativity, even if the tool knows it as one that doesn't
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "antiCommutativityVerbs": ["merge"] }
        """
      And the Swift file:
        """swift
        public func merge(_ one: [Int], _ two: [Int]) -> [Int] { one + two }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | associativity | merge(_:_:) | 70    | Likely |
        | commutativity | merge(_:_:) | 40    | Likely |

    Scenario: A verb for measuring adds 10 to the rule that a larger value never gives a smaller result
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "monotonicityVerbs": ["postage"] }
        """
      And the Swift file:
        """swift
        public func postage(_ grams: Int) -> Double { Double(grams / 100) }
        public func discount(_ items: Int) -> Double { Double(items / 10) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions    | score | tier     |
        | monotonicity | postage(_:)  | 35    | Possible |
        | monotonicity | discount(_:) | 25    | Possible |

    # In a Group every value has an opposite, and here `mirror` gives it. Without the file only `b` is offered.
    Scenario: A verb for turning something around lets a type become a Group
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "inverseElementVerbs": ["mirror"] }
        """
      And the Swift file:
        """swift
        struct Step: Equatable {
          var x: Int
          static let empty: Step = Step(x: 0)
          static func merge(_ first: Step, _ second: Step) -> Step { Step(x: first.x + second.x) }
          static func mirror(_ step: Step) -> Step { Step(x: -step.x) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b'"
      Then it changes these files:
        | file                                                           | change |
        | .swiftinfer/decisions.json                                     | new    |
        | Tests/DemoTests/Generated/SwiftInferRefactors/Step/Group.swift | new    |

    # The reference says that these verbs also add to the score of `inverse-pair`, and uses these two names. They don't:
    # the score is 30 without the file as well. Under `inversePairs`, the same two names add 10. Should the verbs count
    # here, or is the reference wrong?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/847
    @undecided
    Scenario: Such a verb adds nothing to the rule that two functions undo each other
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "inverseElementVerbs": ["mirror", "antipodal"] }
        """
      And the Swift file:
        """swift
        public struct Tile {
            let x: Int
            public static func mirror(_ tile: Tile) -> Tile { Tile(x: -tile.x) }
            public static func antipodal(_ tile: Tile) -> Tile { Tile(x: -tile.x) }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions                 | score | tier     |
        | idempotence  | mirror(_:)                | 35    | Possible |
        | idempotence  | antipodal(_:)             | 35    | Possible |
        | inverse-pair | mirror(_:), antipodal(_:) | 30    | Possible |

    # This is the guide's example, whole. The tool can't read the last two entries as the guide writes them, and then
    # uses none of the file: it warns that it "isn't in the correct format", without saying where, and suggests nothing.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/847
    @wip
    Scenario: The guide's example file works as it stands
      Given the file ".swiftinfer/vocabulary.json":
        """json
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
        """
      And the Swift file:
        """swift
        public func pickle(_ text: String) -> String { text.uppercased() }
        public func unpickle(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions                |
        | round-trip | pickle(_:), unpickle(_:) |

    Scenario: A file that isn't valid JSON gets a warning, and the names the tool knows still count
      Given the file ".swiftinfer/vocabulary.json":
        """
        { "inversePairs": [["pickle", "unpickle"] }
        """
      And the Swift file:
        """swift
        public func normalize(_ text: String) -> String { text.lowercased() }

        public func pickle(_ text: String) -> String { text.uppercased() }
        public func unpickle(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |
      And it says "warning: could not parse vocabulary at .swiftinfer/vocabulary.json"

  Rule: config.toml holds options for every run, and what you type wins over it

    Scenario: `includePossible` shows the hidden suggestions on every run
      Given the file ".swiftinfer/config.toml":
        """toml
        [discover]
        includePossible = true
        """
      And the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        public func loud(_ line: String) -> String { line.uppercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | tier     |
        | idempotence | normalize(_:) | Likely   |
        | idempotence | loud(_:)      | Possible |
      When I run "swift-infer discover --target Demo --no-include-possible"
      Then it suggests:
        | rule        | functions     | tier   |
        | idempotence | normalize(_:) | Likely |

    Scenario: `vocabularyPath` names another list of names, and `--vocabulary` wins over it
      Given the file ".swiftinfer/config.toml":
        """toml
        [discover]
        vocabularyPath = "Tools/names.json"
        """
      And the file "Tools/names.json":
        """json
        { "idempotenceVerbs": ["tidy"] }
        """
      And the file "Tools/other.json":
        """json
        { "idempotenceVerbs": ["clean"] }
        """
      And the Swift file:
        """swift
        public func tidy(_ line: String) -> String { line.lowercased() }
        public func clean(_ line: String) -> String { line.uppercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions |
        | idempotence | tidy(_:)  |
      When I run "swift-infer discover --target Demo --vocabulary Tools/other.json"
      Then it suggests:
        | rule        | functions |
        | idempotence | clean(_:) |

    Scenario: `docstringAdvice` turns off the list of doc comments to test
      Given the file ".swiftinfer/config.toml":
        """toml
        [discover]
        docstringAdvice = false
        """
      And the Swift file:
        """swift
        /// Returns the larger of the two, never less than either.
        public func larger(_ one: Int, _ two: Int) -> Int { one > two ? one : two }
        """
      When I run "swift-infer discover --target Demo"
      Then it says "0 suggestions."
      And it doesn't say "Reference definitions from docstrings"
      When I run "swift-infer discover --target Demo --docstring-advice"
      Then it says "Reference definitions from docstrings (1 function):"

    Scenario: A value of the wrong kind gets a warning, and the default is used
      Given the file ".swiftinfer/config.toml":
        """toml
        [discover]
        includePossible = "yes"
        """
      And the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        public func loud(_ line: String) -> String { line.uppercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |
      And it says "warning: config at .swiftinfer/config.toml: expected boolean for [discover].includePossible, ignoring"

    # The guide says that a number gets a warning, and that a setting the tool doesn't know is ignored, so that a newer
    # version can add some. It doesn't say that one number, even in a setting it doesn't know, loses every other setting
    # in the file. A value of the wrong kind loses only its own. Should the rest of the file still count?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/847
    @undecided
    Scenario: One number in the file, and none of its settings count
      Given the file ".swiftinfer/config.toml":
        """toml
        [discover]
        includePossible = true
        trials = 500
        """
      And the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        public func loud(_ line: String) -> String { line.uppercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |
      And it says "warning: could not parse config at .swiftinfer/config.toml: TOML parse error at line 3: unsupported value '500'"

    Scenario: A misspelt setting is ignored without a word
      The guide says so: an older version must be able to read a newer one's settings.

      Given the file ".swiftinfer/config.toml":
        """toml
        [discover]
        includePosible = true
        """
      And the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        public func loud(_ line: String) -> String { line.uppercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |
      And it doesn't say "warning"

  Rule: `--packs` keeps to some kinds of rule

    # Only `discover --help` tells of it. The kinds are numeric, serialization, collections, algebraic and concurrency.
    Scenario: Only rules about writing and reading back
      Given the Swift file:
        """swift
        public func compress(_ text: String) -> String { text.uppercased() }
        public func decompress(_ text: String) -> String { text.lowercased() }
        public func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions                    |
        | idempotence | normalize(_:)                |
        | round-trip  | compress(_:), decompress(_:) |
      When I run "swift-infer discover --target Demo --packs serialization"
      Then it suggests:
        | rule       | functions                    |
        | round-trip | compress(_:), decompress(_:) |
