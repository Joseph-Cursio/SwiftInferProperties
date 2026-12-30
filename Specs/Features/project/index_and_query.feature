Feature: Listing every rule a project's functions may keep
  `swift-infer index` writes down each rule it thinks a target's functions keep, and `swift-infer query` lists them. A
  rule is something like "doing it twice is the same as doing it once", which the tool calls `idempotence`. These are
  guesses with a score, until `swift-infer verify` has tried them.

  Rule: index writes one file, and query reads it

    Scenario: The index is the only file written
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer index --target Demo"
      Then it exits with 0
      And it says "Indexed 1 suggestion(s)"
      And it changes these files:
        | file                   | change |
        | .swiftinfer/index.json | new    |

    Scenario: A dry run says how many rules there are, and writes nothing
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer index --target Demo --dry-run"
      Then it exits with 0
      And it says "Indexed 1 suggestion(s)"
      And it changes no file

    Scenario: With no index yet, query says to make one
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer query"
      Then it prints:
        """
        No .swiftinfer/index.json found. Run `swift-infer index --target <X>` to build one.
        """

    Scenario: The index also holds the weak guesses that discover hides
      Given the Swift file:
        """swift
        public enum Port {
            public static func parse(_ text: String) -> Int? { Int(text) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions | score | tier     |
        | input-totality | parse(_:) | 30    | Possible |
      When I run "swift-infer index --target Demo"
      And I run "swift-infer query"
      Then it says "2 entries matched."
      And it says "[Possible 35] value-round-trip | Port | parse(_:) — Sources/Demo/Demo.swift:2"
      And it says "[Possible 30] input-totality | Port | parse(_:) — Sources/Demo/Demo.swift:2"

  Rule: query can be asked for some of the rules only

    Scenario Outline: `<option>` lists one rule of the four
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
            public static func parse(_ text: String) -> Int? { Int(text) }
        }
        public func trimmed(_ text: String) -> String { text.filter { $0 != " " } }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer query"
      Then it says "4 entries matched."
      When I run "swift-infer query <option>"
      Then it says "1 entry matched."
      And it says "<rule>"

      Examples:
        | option                      | rule                                                                             |
        | --template value-round-trip | [Possible 35] value-round-trip \| Slug \| parse(_:) — Sources/Demo/Demo.swift:3  |
        | --type none                 | [Likely 70] idempotence \| (none) \| trimmed(_:) — Sources/Demo/Demo.swift:5     |
        | --tier Likely               | [Likely 70] idempotence \| (none) \| trimmed(_:) — Sources/Demo/Demo.swift:5     |
        | --min-score 75              | [Strong 75] idempotence \| Slug \| normalize(_:) — Sources/Demo/Demo.swift:2     |

    Scenario: With a limit, the highest scores are the ones listed
      Given the Swift file:
        """swift
        public func trimmed(_ text: String) -> String { text.filter { $0 != " " } }
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer query --limit 1"
      Then it says "2 entries matched."
      And it says "[Strong 75] idempotence | Slug | normalize(_:)"
      And it doesn't say "trimmed(_:)"

    Scenario: A rule can be found by what was decided about it
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        public func trimmed(_ text: String) -> String { text.filter { $0 != " " } }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "n"
      And I run "swift-infer index --target Demo"
      And I run "swift-infer query --decision rejected"
      Then it says "1 entry matched."
      And it says "[Strong 75] idempotence | Slug | normalize(_:)"

    # The tiers are written with a capital letter: Strong, Likely, Possible. A name that isn't one finds nothing, and
    # the answer is the same as for a project that has no such rule. A wrong `--surface` gets a warning that lists the
    # right ones. Should a wrong tier, rule or decision get one too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/886
    @undecided
    Scenario: A mistyped tier finds nothing, without a warning
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer query --tier strong"
      Then it exits with 0
      And it prints:
        """
        No entries match.
        """

    # Today it prints "No entries match." and exits with 0, as if the project had no rules. `report`, `insights`,
    # `docc` and `suggest-refactors` read a missing file as an empty index too.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/886
    @wip
    Scenario: An index file that isn't there is named, not read as an empty one
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer query --index-path .swiftinfer/indx.json"
      Then it says ".swiftinfer/indx.json"

  Rule: Indexing again updates the target's rules, and drops none unless told to

    Scenario: A rule whose function is gone stays in the index, as history
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
            public static func trimmed(_ text: String) -> String { text.filter { $0 != " " } }
        }
        """
      When I run "swift-infer index --target Demo"
      And the Swift file is changed to:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      And I run "swift-infer index --target Demo"
      And I run "swift-infer query"
      Then it says "2 entries matched."
      And it says "[Strong 75] idempotence | Slug | normalize(_:)"
      And it says "[Strong 75] idempotence | Slug | trimmed(_:)"

    Scenario: `--fresh` drops a rule whose function is gone
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
            public static func trimmed(_ text: String) -> String { text.filter { $0 != " " } }
        }
        """
      When I run "swift-infer index --target Demo"
      And the Swift file is changed to:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      And I run "swift-infer index --target Demo --fresh"
      And I run "swift-infer query"
      Then it says "1 entry matched."
      And it says "[Strong 75] idempotence | Slug | normalize(_:)"

    Scenario: Indexing one target keeps the rules of the others
      Given the file "Package.swift":
        """swift
        // swift-tools-version: 6.1
        import PackageDescription

        let package = Package(name: "Demo", targets: [.target(name: "Demo"), .target(name: "Paths")])
        """
      And the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      And the file "Sources/Paths/Paths.swift":
        """swift
        public enum Folder {
            public static func trimmed(_ path: String) -> String { path.filter { $0 != " " } }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer index --target Paths --fresh"
      And I run "swift-infer query"
      Then it says "2 entries matched."
      And it says "[Strong 75] idempotence | Slug | normalize(_:) — Sources/Demo/Demo.swift:2"
      And it says "[Strong 75] idempotence | Folder | trimmed(_:) — Sources/Paths/Paths.swift:2"

  Rule: The index also holds rules about how an app's state changes

    # A function that takes a state and an action and gives back the next state is how some apps keep their state, and
    # the tool has rules for those. `merge` takes two tallies, so it is read as one of them, with a tally for its
    # action. A library with no app state is then told about "unknown actions". Should two of the same type count?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/871
    @undecided
    Scenario: A function that merges two values is also listed as one that keeps an app's state
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer query"
      Then it says "4 entries matched."
      And it says "[Likely 70] commutativity | Tally | merge(_:_:)"
      And it says "[Likely 70] associativity | Tally | merge(_:_:)"
      And it says "[Possible 30] determinism | Tally.merge | reduce(s, a) == reduce(s, a)"
      And it says "[Possible 30] unknown-action-is-no-op | Tally.merge | reduce(s, unknown) == s"
