Feature: Which functions of two values get a commutativity or associativity suggestion
  Commutativity says that swapping the two values makes no difference: `merge(a, b) == merge(b, a)`. Associativity says
  that grouping doesn't either: `merge(merge(a, b), c) == merge(a, merge(b, c))`, so a long list can be combined in
  parts. `swift-infer discover` suggests both from a function's types and name (docs/user/reference.md, Templates).

  # Suggestions marked Possible are guesses. `discover` hides them unless it is run with --include-possible.

  Rule: The function takes two values of one type and returns a third

    Scenario: A function that takes or returns anything else gets neither
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func merge(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        func add(_ tally: Tally, _ coins: Int) -> Tally { Tally(coins: tally.coins + coins) }
        func combine(_ first: Tally, _ second: Tally) -> String { "\(first.coins) and \(second.coins)" }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | associativity | merge(_:_:) | 70    | Likely |
        | commutativity | merge(_:_:) | 70    | Likely |

    Scenario: The value a method is called on counts as the first
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          func merge(_ other: Tally) -> Tally { Tally(coins: coins + other.coins) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | commutativity | merge(_:) | 70    | Likely |
        | associativity | merge(_:) | 70    | Likely |

  Rule: The name has to suggest it, since the types alone say little

    Scenario Outline: <name> suggests both rules
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func <name>(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions    | score | tier   |
        | associativity | <name>(_:_:) | 70    | Likely |
        | commutativity | <name>(_:_:) | 70    | Likely |

      Examples:
        | name    |
        | add     |
        | combine |
        | merge   |

    # `larger` keeps both rules. docs/user/reference.md gives 30 points for the types alone, which would be a hidden
    # guess, as it is for idempotence. The tool takes 20 of them off again, on purpose, and the page doesn't say so.
    # Is it the page that should change?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/889
    @undecided
    Scenario: `larger` gets neither rule, even as a hidden guess
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func larger(_ first: Tally, _ second: Tally) -> Tally { first.coins > second.coins ? first : second }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

    # Swift's naming guidelines call for `adding` and `merging` when a method returns a new value. For idempotence the
    # tool knows both forms, `sort` and `sorted`. Should these names count as `add` and `merge` do?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/861
    @undecided
    Scenario: adding and merging, the names Swift recommends, suggest neither rule
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func adding(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        func merging(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

    Scenario: A project can add a name of its own
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "commutativityVerbs": ["pool"] }
        """
      And the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func pool(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions  | score | tier   |
        | associativity | pool(_:_:) | 70    | Likely |
        | commutativity | pool(_:_:) | 70    | Likely |

    # A greatest common divisor keeps both rules, as do `min`, `max` and `lcm`. The name counts for swapping only.
    # docs/user/reference.md says that associativity uses the same names as commutativity. Should it be shown as well?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851
    @undecided
    Scenario: gcd is offered for swapping, and only as a hidden guess for grouping
      Given the Swift file:
        """swift
        func gcd(_ first: Int, _ second: Int) -> Int { second == 0 ? first : gcd(second, first % second) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule               | functions | score | tier     |
        | binary-idempotence | gcd(_:_:) | 70    | Likely   |
        | commutativity      | gcd(_:_:) | 70    | Likely   |
        | associativity      | gcd(_:_:) | 30    | Possible |

  Rule: A name can say that the order matters

    Scenario: append is a hidden guess for grouping, and subtract gets nothing
      Given the Swift file:
        """swift
        struct Line: Equatable { var words: [String] }

        func append(_ first: Line, _ second: Line) -> Line { Line(words: first.words + second.words) }
        func subtract(_ first: Line, _ second: Line) -> Line {
          Line(words: first.words.filter { !second.words.contains($0) })
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule          | functions    | score | tier     |
        | associativity | append(_:_:) | 30    | Possible |

    # `join("a", "b")` is "ab" and `join("b", "a")` is "ba". The name is taken for the `join` of mathematics, and
    # shown by default for the rule that is false. The one that is true is hidden. Should `join` count for text and lists?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851
    @undecided
    Scenario: Joining two texts is offered as if the order made no difference
      Given the Swift file:
        """swift
        func join(_ first: String, _ second: String) -> String { first + second }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule          | functions  | score | tier     |
        | commutativity | join(_:_:) | 70    | Likely   |
        | associativity | join(_:_:) | 30    | Possible |

    # The project's own word takes off 30, and the built-in one still adds 40. Should what a project says about its own
    # function win?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851
    @undecided
    Scenario: A project that says order matters to its merge is still asked about swapping
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "antiCommutativityVerbs": ["merge"] }
        """
      And the Swift file:
        """swift
        struct Settings: Equatable { var theme: String? }

        func merge(_ mine: Settings, _ theirs: Settings) -> Settings { Settings(theme: mine.theme ?? theirs.theme) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | associativity | merge(_:_:) | 70    | Likely |
        | commutativity | merge(_:_:) | 40    | Likely |
