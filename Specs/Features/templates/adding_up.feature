Feature: Methods whose amounts add up
  Paying in 20 and then 30 should leave an account as paying in 50 does. discover calls this rule composition: doing
  it twice, with two amounts, is the same as doing it once with their sum. It suggests it for a method that changes
  its value in place, takes one number, and has a name such as add, deposit, increment or advance.

  Rule: The name and the number are enough for a Strong suggestion

    Scenario: deposit gets the rule, and scale, which doesn't add, gets none
      Given the Swift file:
        """swift
        public struct Account: Equatable {
            public var balance: Int
            public mutating func deposit(_ amount: Int) { balance += amount }
            public mutating func scale(by factor: Int) { balance *= factor }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions           | score | tier   |
        | composition | Account.deposit(_:) | 85    | Strong |

    Scenario: The suggestion warns of a method that stops at a limit
      Given the Swift file:
        """swift
        public struct Volume: Equatable {
            public var level: Int
            public mutating func increment(by step: Int) { level = min(level + step, 10) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then the doubts about the composition of "Volume.increment(by:)" include "clamps at a maximum"

    # Queueing ticket 2 and then 3 isn't queueing ticket 5. The method takes a number and its name is `add`, so it is
    # suggested as Strong, at 85. `append` and `add(price:)` on a list of numbers do the same. The code isn't looked
    # at.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851
    @wip
    Scenario: Adding a number to a list isn't adding up
      Given the Swift file:
        """swift
        public struct Queue: Equatable {
            public var tickets: [Int]
            public mutating func add(_ ticket: Int) { tickets.append(ticket) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

  Rule: A label such as to, at or until names a place, and not an amount, and rules it out

    Scenario: Advancing to a place isn't suggested, and advancing by a distance is
      Given the Swift file:
        """swift
        public struct Reader: Equatable {
            public var position: Int
            public mutating func advance(to place: Int) { position = max(position, place) }
        }
        public struct Counter: Equatable {
            public var count: Int
            public mutating func advance(by distance: Int) { count += distance }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions            | score | tier   |
        | composition | Counter.advance(by:) | 85    | Strong |

    # Adding 1 at place 2 and then at place 3 isn't adding 1 at place 5. `index` isn't among the labels that are read as a
    # place, so this is suggested as Strong, at 85. With the label `at` it isn't.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851
    @wip
    Scenario: Adding one at an index isn't adding up
      Given the Swift file:
        """swift
        public struct Tallies: Equatable {
            public var counts: [Int]
            public mutating func increment(index: Int) { counts[index] += 1 }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing
