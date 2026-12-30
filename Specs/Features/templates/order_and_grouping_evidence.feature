Feature: What else counts for or against commutativity and associativity
  order_and_grouping.feature shows which functions of two values are asked whether swapping or grouping makes a
  difference. This shows what then raises that suggestion, lowers it, warns about it or drops it: how the project uses
  the function, what its comments and tests say, and the type it works on.

  Rule: How a project uses a function is evidence

    Scenario: A function that reduce uses is offered for grouping
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func pool(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        func total(_ tallies: [Tally]) -> Tally { tallies.reduce(Tally(coins: 0), pool) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule          | functions  | score | tier   |
        | associativity | pool(_:_:) | 50    | Likely |

    # The same `reduce`, with the call written out. docs/user/reference.md gives 20 points "when corpus uses the function
    # as a reducer". Only a function named as the argument is seen. Should this count?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/866
    @undecided
    Scenario: A function that reduce calls inside a closure isn't offered
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func pool(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        func total(_ tallies: [Tally]) -> Tally { tallies.reduce(Tally(coins: 0)) { pool($0, $1) } }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

    Scenario: A test that swaps the two values makes commutativity Strong
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func merge(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func orderMakesNoDifference() {
          let mine = Tally(coins: 1), yours = Tally(coins: 2)
          #expect(merge(mine, yours) == merge(yours, mine))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | commutativity | merge(_:_:) | 90    | Strong |
        | associativity | merge(_:_:) | 70    | Likely |

    # The test takes off 25, as docs/user/reference.md says. But it is a counterexample: the rule is false for these two
    # settings, so it can't hold for all. Should the suggestion be dropped?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/865
    @undecided
    Scenario: A test that shows the order matters lowers the score, but the rule is still shown
      Given the Swift file:
        """swift
        struct Settings: Equatable { var theme: String? }

        func merge(_ mine: Settings, _ theirs: Settings) -> Settings { Settings(theme: mine.theme ?? theirs.theme) }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func mineWins() {
          let mine = Settings(theme: "dark"), theirs = Settings(theme: "light")
          #expect(merge(mine, theirs) != merge(theirs, mine))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | associativity | merge(_:_:) | 70    | Likely |
        | commutativity | merge(_:_:) | 45    | Likely |

  Rule: A comment that states the rule raises it

    Scenario: "The order of the arguments doesn't matter" makes commutativity Strong
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        /// The order of the arguments doesn't matter.
        func merge(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | commutativity | merge(_:_:) | 85    | Strong |
        | associativity | merge(_:_:) | 70    | Likely |

    Scenario: "Not commutative" doesn't raise it
      Given the Swift file:
        """swift
        struct Settings: Equatable { var theme: String? }

        /// Not commutative: mine wins.
        func merge(_ mine: Settings, _ theirs: Settings) -> Settings { Settings(theme: mine.theme ?? theirs.theme) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | commutativity | merge(_:_:) | 70    | Likely |
        | associativity | merge(_:_:) | 70    | Likely |

    # Today "Neither" isn't read as a no. Both rules rise to 85 (Strong), with the comment as a reason.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/849
    @wip
    Scenario: "Neither commutative nor associative" doesn't raise either
      Given the Swift file:
        """swift
        struct Pair: Equatable { var left: Int, right: Int }

        /// Neither commutative nor associative.
        func combine(_ first: Pair, _ second: Pair) -> Pair { Pair(left: first.left - second.right, right: 1) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions     | score | tier   |
        | associativity | combine(_:_:) | 70    | Likely |
        | commutativity | combine(_:_:) | 70    | Likely |

  Rule: The type can speak against a rule

    Scenario: A sum of Doubles loses 10 points, since adding them rounds
      `(0.1 + 0.2) + 0.3` isn't `0.1 + (0.2 + 0.3)`.

      Given the Swift file:
        """swift
        func add(_ first: Double, _ second: Double) -> Double { first + second }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | commutativity | add(_:_:) | 60    | Likely |
        | associativity | add(_:_:) | 60    | Likely |
      And the doubts about the associativity of "add(_:_:)" include "exact-equality auto-sampling fails"

    Scenario: Merging two arrays comes with a warning that joining them is ordered
      Given the Swift file:
        """swift
        func merge(_ first: [Int], _ second: [Int]) -> [Int] { first + second }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | associativity | merge(_:_:) | 70    | Likely |
        | commutativity | merge(_:_:) | 70    | Likely |
      And the doubts about the commutativity of "merge(_:_:)" include "+ is NOT commutative"

    Scenario: A union that keeps an order isn't offered for swapping
      The same songs in another order are another playlist.

      Given the Swift file:
        """swift
        struct Playlist: Equatable, RandomAccessCollection {
          var songs: [String]
          var startIndex: Int { 0 }
          var endIndex: Int { songs.count }
          subscript(position: Int) -> String { songs[position] }

          static func union(_ first: Playlist, _ second: Playlist) -> Playlist {
            Playlist(songs: first.songs + second.songs.filter { !first.songs.contains($0) })
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions   | score | tier   |
        | binary-idempotence | union(_:_:) | 70    | Likely |
        | associativity      | union(_:_:) | 70    | Likely |

    Scenario: A union of a type that isn't a collection is offered for swapping
      Given the Swift file:
        """swift
        struct Tags: Equatable {
          var names: Set<String>
          static func union(_ first: Tags, _ second: Tags) -> Tags { Tags(names: first.names.union(second.names)) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions   | score | tier   |
        | associativity      | union(_:_:) | 70    | Likely |
        | commutativity      | union(_:_:) | 70    | Likely |
        | binary-idempotence | union(_:_:) | 70    | Likely |

  Rule: A rule that is certain to fail, or is checked elsewhere, isn't offered

    Scenario: A merge that picks at random gets neither
      Given the Swift file:
        """swift
        struct Tally: Equatable { var coins: Int }

        func merge(_ first: Tally, _ second: Tally) -> Tally { Bool.random() ? first : second }
        func add(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | associativity | add(_:_:) | 70    | Likely |
        | commutativity | add(_:_:) | 70    | Likely |

    Scenario: The + of a type of its own is a hidden guess
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static func + (first: Tally, second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule          | functions        | score | tier     |
        | associativity | +(first:second:) | 30    | Possible |
        | commutativity | +(first:second:) | 30    | Possible |

    Scenario: The + of an AdditiveArithmetic type isn't offered, as that protocol already promises both rules
      PropertyLawKit has a check for every AdditiveArithmetic type.

      Given the Swift file:
        """swift
        struct Tally: AdditiveArithmetic {
          var coins: Int
          static let zero: Tally = Tally(coins: 0)
          static func + (first: Tally, second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
          static func - (first: Tally, second: Tally) -> Tally { Tally(coins: first.coins - second.coins) }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing
