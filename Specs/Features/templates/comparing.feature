Feature: Functions that compare two values
  A function that says which of two values comes first is what `sorted(by:)` takes, and sorting may crash if its
  answers contradict each other. One that says whether two values are equal must not contradict itself either: if a
  equals b and b equals c, then a equals c. discover calls these rules comparator and equivalence-relation.

  Rule: A function of two values that is named for an order must keep one
    A method, as in `first.startsBefore(second)`, is taken for a yes or no function only.

    Scenario: A function that says which value comes before the other gets the rule
      Using <= is the usual mistake: two equal values would each come before the other.

      Given the Swift file:
        """swift
        public struct Slot { public var start: Int; public var end: Int }
        public func startsBefore(_ first: Slot, _ second: Slot) -> Bool { first.start <= second.start }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions          | score | tier   |
        | comparator | startsBefore(_:_:) | 40    | Likely |
      And the doubts about the comparator of "startsBefore(_:_:)" include "`{ $0.name <= $1.name }` is REFLEXIVE"

  Rule: A function named for equality must behave like ==

    Scenario: isEqual(to:) and areEqual get the rule
      Given the Swift file:
        """swift
        public struct Reading {
            public var degrees: Double
            public func isEqual(to other: Reading) -> Bool { abs(degrees - other.degrees) < 0.5 }
        }
        public func areEqual(_ first: String, _ second: String) -> Bool { first.lowercased() == second.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                 | functions      | score | tier   |
        | equivalence-relation | isEqual(to:)   | 40    | Likely |
        | equivalence-relation | areEqual(_:_:) | 40    | Likely |

    Scenario: The suggestion warns that "nearly equal" breaks the rule
      Given the Swift file:
        """swift
        public struct Reading {
            public var degrees: Double
            public func isEqual(to other: Reading) -> Bool { abs(degrees - other.degrees) < 0.5 }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then the doubts about the equivalence-relation of "isEqual(to:)" include "If your notion has a tolerance, this law is probably false"

    Scenario: Equal to a value of another type is only a yes or no
      Given the Swift file:
        """swift
        public struct Reading {
            public var degrees: Double
            public func isEqual(to limit: Double) -> Bool { degrees == limit }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions    | score | tier     |
        | predicate | isEqual(to:) | 20    | Possible |

  Rule: The rules of Comparable, Hashable and the like are left to PropertyLawKit

    Scenario: A Comparable type gets no suggestion, but a note
      The < here is wrong: 1.5 comes before 2.0, and 2.0 before 1.5.

      Given the Swift file:
        """swift
        public struct Version: Comparable {
            public var major: Int
            public var minor: Int
            public static func < (first: Version, second: Version) -> Bool {
                first.major < second.major || first.minor < second.minor
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing
      And it says "1 carrier(s) have conformances whose laws PropertyLawKit checks"

    # The note only gives the number of types, and there is another command that writes the tests for them,
    # `scaffold-kit-suites`. Should the note name the types and that command?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/856
    @undecided
    Scenario: The note doesn't say which type it is about
      Given the Swift file:
        """swift
        public struct Version: Comparable {
            public var major: Int
            public static func < (first: Version, second: Version) -> Bool { first.major < second.major }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it says "1 carrier(s) have conformances whose laws PropertyLawKit checks"
      And it doesn't say "Version"
      And it doesn't say "scaffold-kit-suites"
