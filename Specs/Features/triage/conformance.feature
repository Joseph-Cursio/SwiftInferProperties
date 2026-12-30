Feature: Accepting several rules at once, as a protocol
  Sometimes the rules suggested for a type add up to a protocol of SwiftPropertyLaws. `discover --interactive` then also
  takes the answer `b`, for "Conformance". It writes an extension that makes the type conform, instead of a test for
  the one rule.

  # The protocols here are about combining two values of a type. In a Semigroup the grouping doesn't matter. A Monoid
  # also has a value that changes nothing, such as an empty tally. In a CommutativeMonoid the order doesn't matter
  # either, and in a Group every value has an opposite.

  Rule: `b` is offered only when a type's rules add up to a protocol

    Scenario: A merge whose grouping doesn't matter makes a Semigroup
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b, s"
      Then the decisions in ".swiftinfer/decisions.json" are:
        | rule          | decision              |
        | commutativity | acceptedAsConformance |
        | associativity | skipped               |
      And it changes these files:
        | file                                                                | change |
        | .swiftinfer/decisions.json                                          | new    |
        | Tests/DemoTests/Generated/SwiftInferRefactors/Tally/Semigroup.swift | new    |
      And the file "Tests/DemoTests/Generated/SwiftInferRefactors/Tally/Semigroup.swift" has:
        """swift
        extension Tally: Semigroup {
            public static func combine(_ lhs: Tally, _ rhs: Tally) -> Tally {
                Self.merge(lhs, rhs)
            }
        }
        """

    Scenario: With an empty value as well, it makes a CommutativeMonoid
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static let empty: Tally = Tally(votes: 0)
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b"
      Then it changes these files:
        | file                                                                        | change |
        | .swiftinfer/decisions.json                                                  | new    |
        | Tests/DemoTests/Generated/SwiftInferRefactors/Tally/CommutativeMonoid.swift | new    |
      And the file "Tests/DemoTests/Generated/SwiftInferRefactors/Tally/CommutativeMonoid.swift" has:
        """swift
        extension Tally: CommutativeMonoid {
            public static func combine(_ lhs: Tally, _ rhs: Tally) -> Tally {
                Self.merge(lhs, rhs)
            }
            public static var identity: Tally { Self.empty }
        }
        """

    Scenario: When two protocols fit, `b'` takes the second
      `b` would make Money a CommutativeMonoid.

      Given the Swift file:
        """swift
        struct Money: Equatable {
          var cents: Int
          static let zero: Money = Money(cents: 0)
          static func add(_ first: Money, _ second: Money) -> Money {
            Money(cents: first.cents + second.cents)
          }
          static func negate(_ money: Money) -> Money { Money(cents: -money.cents) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b'"
      Then it says "Conformance (B) / Conformance' (B')"
      And it changes these files:
        | file                                                            | change |
        | .swiftinfer/decisions.json                                      | new    |
        | Tests/DemoTests/Generated/SwiftInferRefactors/Money/Group.swift | new    |
      And the file "Tests/DemoTests/Generated/SwiftInferRefactors/Money/Group.swift" has:
        """swift
        extension Money: Group {
            public static func combine(_ lhs: Money, _ rhs: Money) -> Money {
                Self.add(lhs, rhs)
            }
            public static var identity: Money { Self.zero }
            public static func inverse(_ value: Money) -> Money {
                Self.negate(value)
            }
        }
        """

    Scenario: A function that makes no protocol leaves `b` meaning nothing
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b, n"
      Then it says "Unrecognized input 'b'. Type ? for help."
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule        | decision |
        | idempotence | rejected |

    Scenario: A type gets one conformance in a run, so `b` isn't offered for its next suggestion
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b, b, n"
      Then it says "[2/2] Accept (A) / Skip (s) / Reject (n) / Help (?)"
      And it says "Unrecognized input 'b'. Type ? for help."
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule          | decision              |
        | commutativity | acceptedAsConformance |
        | associativity | rejected              |

    # docs/user/guide.md shows "B (Semigroup)". The prompt says only "Conformance (B)", and nothing else on the screen
    # names the protocol, so you learn which one you have accepted when the file is there.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/837
    @wip
    Scenario: The question names the protocol
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "s"
      Then it says "B (Semigroup)"

    # Today it makes a Semilattice, which promises that merging a tally with itself changes nothing. Two votes and two
    # votes make four. The tool takes that rule from `normalize`, another function, which only keeps its own result.
    # When such a function is listed first, the extension even calls it in place of `merge`, with one argument too many.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/836
    @wip
    Scenario: A rule about another function of the type isn't counted for the merge
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static let empty: Tally = Tally(votes: 0)
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
          static func normalize(_ tally: Tally) -> Tally { Tally(votes: max(0, tally.votes)) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b"
      Then it changes these files:
        | file                                                                        | change |
        | .swiftinfer/decisions.json                                                  | new    |
        | Tests/DemoTests/Generated/SwiftInferRefactors/Tally/CommutativeMonoid.swift | new    |

  Rule: The file is ready for the test target it is written into

    # Today its one import is PropertyLawKit, so the test target stops building: "cannot find type 'Tally' in scope".
    # The file for a single test does import the module.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/836
    @wip
    Scenario: It imports the module that the type is in
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b"
      Then the file "Tests/DemoTests/Generated/SwiftInferRefactors/Tally/Semigroup.swift" has:
        """swift
        @testable import Demo
        """

    # Today it says `Self.merge(lhs, rhs)`, as if `merge` were static, and that doesn't compile. Nor does the extension
    # of Int that `b` writes for a function outside any type, such as `func merge(_ first: Int, _ second: Int) -> Int`.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/836
    @wip
    Scenario: A method is called on the first value
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          func merge(_ other: Tally) -> Tally { Tally(votes: votes + other.votes) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b"
      Then the file "Tests/DemoTests/Generated/SwiftInferRefactors/Tally/Semigroup.swift" has:
        """swift
        lhs.merge(rhs)
        """

    # Today the path is a full one, such as /Users/ana/Demo/Sources/Demo/Demo.swift:3, in a file meant to be committed.
    # The file for a single test gives the path from the package's root.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/836
    @wip
    Scenario: It says where the function is, in a way that reads the same on every computer
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b"
      Then the file "Tests/DemoTests/Generated/SwiftInferRefactors/Tally/Semigroup.swift" has:
        """
        // Source: Sources/Demo/Demo.swift:3
        """

    # Conforming runs no test by itself, though docs/user/guide.md says that it "exercises all of Semigroup's laws on
    # every CI run". The file sends you to `swift package protolawcheck`, which doesn't exist, and the real command,
    # `propertylawcheck`, doesn't see an extension in the test target. SwiftPropertyLaws has a function that checks the
    # rules, and a test can call it.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/836
    @wip
    Scenario: A test that checks the protocol's rules comes with it
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b"
      Then the file "Tests/DemoTests/Generated/SwiftInferRefactors/Tally/Semigroup.swift" has:
        """
        checkSemigroupPropertyLaws
        """
