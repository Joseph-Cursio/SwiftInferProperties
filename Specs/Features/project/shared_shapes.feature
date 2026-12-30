Feature: Finding types that could share code
  Two types can often be merged in the same way: the order doesn't matter, nor does the grouping, and one value changes
  nothing. `swift-infer insights` points out such types, as they could share a protocol. `swift-infer suggest-refactors`
  points out a single type with many rules, which could conform to one. Both only read the index that
  `swift-infer index` wrote.

  Rule: insights groups types whose operations keep the same rules

    Scenario: Two types that merge in the same way are a group
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static let empty: Tally = Tally(votes: 0)
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        public struct Peak: Equatable {
            public var height: UInt
            public static let empty: Peak = Peak(height: 0)
            public static func merge(_ first: Peak, _ second: Peak) -> Peak {
                first.height > second.height ? first : second
            }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer insights"
      Then it says:
        """
        ▸ 2 types share a commutative monoid shape
             Peak   merge(_:_:)   [Likely]
             Tally   merge(_:_:)   [Likely]
           → Consider a shared protocol
        """
      And it changes no file

    Scenario: A type with no empty value isn't in the group
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static let empty: Tally = Tally(votes: 0)
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        public struct Peak: Equatable {
            public var height: Int
            public static func merge(_ first: Peak, _ second: Peak) -> Peak {
                first.height > second.height ? first : second
            }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer insights"
      Then it prints:
        """
        No cross-type algebraic structure found (need ≥2 types sharing a Strong/Likely shape).
        """

    Scenario: A group smaller than `--min-types` isn't shown
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        public struct Peak: Equatable {
            public var height: Int
            public static func merge(_ first: Peak, _ second: Peak) -> Peak {
                first.height > second.height ? first : second
            }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer insights --min-types 2"
      Then it says "▸ 2 types share a commutative semigroup shape"
      When I run "swift-infer insights --min-types 3"
      Then it prints:
        """
        No cross-type algebraic structure found (need ≥3 types sharing a Strong/Likely shape).
        """

    # `b` is the answer that writes a conformance. The first suggestion is the empty value of `Tally`.
    Scenario: Once one type of a group has a conformance, the others are named as still without
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static let empty: Tally = Tally(votes: 0)
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        public struct Peak: Equatable {
            public var height: UInt
            public static let empty: Peak = Peak(height: 0)
            public static func merge(_ first: Peak, _ second: Peak) -> Peak {
                first.height > second.height ? first : second
            }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b"
      And I run "swift-infer index --target Demo"
      And I run "swift-infer insights"
      Then it says "Note: Tally already conforms to a protocol; Peak has the same shape but no conformance."

  Rule: suggest-refactors points out a type with three rules or more of a kind

    Scenario: A type that can be merged in any order, with an empty value, could have a conformance
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static let empty: Tally = Tally(votes: 0)
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer suggest-refactors"
      Then it says:
        """
        1 refactor cluster found.

        [Tally] 3 inferred properties — algebraic-structure cluster
          templates: associativity ×1, commutativity ×1, identity-element ×1
        """
      And it changes no file

    Scenario: A type with two rules is shown only when asked for
      Given the Swift file:
        """swift
        public struct Peak: Equatable {
            public var height: Int
            public static func merge(_ first: Peak, _ second: Peak) -> Peak {
                first.height > second.height ? first : second
            }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer suggest-refactors"
      Then it prints:
        """
        No refactor clusters match.
        """
      When I run "swift-infer suggest-refactors --min-suggestions 2"
      Then it says "[Peak] 2 inferred properties — algebraic-structure cluster"

    Scenario: A type with three functions that can be done twice is another kind
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
            public static func sanitize(_ text: String) -> String { text.filter { $0 != "/" } }
            public static func trimmed(_ text: String) -> String { text.filter { $0 != " " } }
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer suggest-refactors"
      Then it says "[Slug] 3 inferred properties — idempotence cluster"
