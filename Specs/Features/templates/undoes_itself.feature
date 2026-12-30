Feature: Functions that undo themselves
  Negating a number twice gives back the number. discover calls this rule involution, and suggests it by name, as
  nearly every other function from a type to itself breaks it. It is the opposite of idempotence, where the second
  time changes nothing: see idempotence.feature.

  Rule: The name has to say it

    Scenario: A function named negate gets the rule, and one named rotate doesn't
      Given the Swift file:
        """swift
        public func negate(_ number: Int) -> Int { -number }
        public func rotate(_ number: Int) -> Int { 360 - number }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions  | score | tier   |
        | involution | negate(_:) | 70    | Likely |
      And the reasons for the involution of "negate(_:)" are:
        """
        Type-symmetry signature: T -> T (T = Int) (+30)
        Involution verb match: 'negate' — applying it twice returns the original, so it owes `f(f(x)) == x` (+40)
        """

    Scenario: A method that gives back a changed copy gets the rule
      Given the Swift file:
        """swift
        public struct Table: Equatable {
            public var rows: [[Int]]

            public func transposed() -> Table {
                Table(rows: (rows.first ?? []).indices.map { column in rows.map { $0[column] } })
            }
            public func reversed() -> Table { Table(rows: rows.reversed()) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions    | score | tier   |
        | involution | reversed()   | 70    | Likely |
        | involution | transposed() | 70    | Likely |

    Scenario: The result must have the type that went in
      Given the Swift file:
        """swift
        public func reversed(_ text: String) -> [Character] { text.reversed() }
        public func inverted(_ mask: UInt8) -> UInt8 { ~mask }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions    |
        | involution | inverted(_:) |

  Rule: A function can't be suggested to undo itself and to change nothing the second time

    Scenario: The other rule is dropped, even from the full list
      Given the Swift file:
        """swift
        public func inverted(_ mask: UInt8) -> UInt8 { ~mask }
        public func masked(_ mask: UInt8) -> UInt8 { mask & 0x0F }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions    | score | tier     |
        | involution  | inverted(_:) | 70    | Likely   |
        | idempotence | masked(_:)   | 30    | Possible |

  Rule: A method that undoes itself in place gets neither rule

    Scenario: invert, negate, reverse and toggle aren't suggested as idempotent
      `close` is, so the methods were looked at.

      Given the Swift file:
        """swift
        public struct Door: Equatable {
            public var isOpen = false
            public var marks: [Int] = []
            public mutating func toggle() { isOpen.toggle() }
            public mutating func invert() { isOpen.toggle() }
            public mutating func negate() { marks = marks.map { -$0 } }
            public mutating func reverse() { marks.reverse() }
            public mutating func close() { isOpen = false }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions    | score | tier   |
        | idempotence | Door.close() | 45    | Likely |

    # discover knows `transposed` as a function that undoes itself. But `transpose`, `conjugate`, `flip` and `mirror`
    # aren't among the names of methods that do so in place, so they are suggested as idempotent, which is false.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851
    @wip
    Scenario: transpose isn't suggested as idempotent
      Given the Swift file:
        """swift
        public struct Table: Equatable {
            public var rows: [[Int]]

            public mutating func transpose() {
                rows = (rows.first ?? []).indices.map { column in rows.map { $0[column] } }
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing
