Feature: A rule of your own that a function must not break
  A type often has a rule of its own: a queue never holds more than it has room for. A property that returns a Bool
  can say whether a value keeps it. With @CheckProperty you can ask that a function never breaks it: given a value
  that keeps the rule, the result keeps it too. discover calls this invariant-preservation.

  # discover only reads this code. The compiler refuses it: it can't tell which type `\.fits` belongs to, and the macro
  # wants a function that takes a value and returns one, not a method that changes it. No other way to write it that we
  # tried compiles either.
  # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/898

  Rule: A property of your own is used only where you ask for it

    A test that a count stays the same can bring in a suggestion with this name too: see
    testlifter/other_rules.feature.

    Scenario: A marked function is a Strong suggestion, and an unmarked one gets none
      Given the Swift file:
        """swift
        import SwiftInferMacro

        public struct Queue: Equatable {
            public var waiting: [Int]
            public var room: Int
            public var fits: Bool { waiting.count <= room }

            @CheckProperty(.preservesInvariant(\.fits))
            public mutating func enqueue(_ ticket: Int) { waiting.append(ticket) }

            public mutating func insert(_ ticket: Int) { waiting.insert(ticket, at: 0) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                   | functions   | score | tier   |
        | invariant-preservation | enqueue(_:) | 80    | Strong |
      And the reasons for the invariant-preservation of "enqueue(_:)" are:
        """
        @CheckProperty(.preservesInvariant(\.fits)) annotation present (+80)
        """

    Scenario: The suggestion warns that the name of the property isn't checked
      discover doesn't look for the property: here `fitz` should be `fits`.

      Given the Swift file:
        """swift
        import SwiftInferMacro

        public struct Queue: Equatable {
            public var waiting: [Int]

            @CheckProperty(.preservesInvariant(\.fitz))
            public mutating func enqueue(_ ticket: Int) { waiting.append(ticket) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                   | functions   |
        | invariant-preservation | enqueue(_:) |
      And the doubts about the invariant-preservation of "enqueue(_:)" include "user-side compile error if it doesn't resolve"

    # Only the first is read, and nothing says that the second was left out. Should each get a suggestion of its own?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/856
    @undecided
    Scenario: Of two marks on one function only the first counts
      Given the Swift file:
        """swift
        import SwiftInferMacro

        public struct Queue: Equatable {
            public var waiting: [Int]
            public var room: Int
            public var fits: Bool { waiting.count <= room }
            public var isInOrder: Bool { waiting == waiting.sorted() }

            @CheckProperty(.preservesInvariant(\.fits))
            @CheckProperty(.preservesInvariant(\.isInOrder))
            public mutating func enqueue(_ ticket: Int) { waiting.append(ticket) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                   | functions   | score | tier   |
        | invariant-preservation | enqueue(_:) | 80    | Strong |
      And it doesn't say "isInOrder"
