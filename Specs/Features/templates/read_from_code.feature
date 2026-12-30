Feature: Rules read out of a function's own code
  Sometimes the code itself says what the result will be: an early return on the first line, the characters it
  replaces, the order it sorts by. discover turns that into a rule. A test of it passes today, as it comes from the
  code, but it fails if a later change breaks what the code used to do.

  Rule: An early return on the first line says what the answer is for those values

    Scenario Outline: <form> is read as a rule
      Given the Swift file:
        """swift
        public func discount(_ price: Int) -> Int {
            <code>
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule         | functions    | score | tier   |
        | guard-domain | discount(_:) | 40    | Likely |
      And the reasons for the guard-domain of "discount(_:)" are:
        """
        the body states it: <rule> (+40)
        """

      Examples:
        | form                  | code                                                 | rule                                  |
        | A guard               | guard price > 0 else { return 0 }; return price / 10 | !(price > 0) ⟹ discount(price) == 0   |
        | An if                 | if price <= 0 { return 0 }; return price / 10        | (price <= 0) ⟹ discount(price) == 0   |
        | A choice made with ?: | price > 500 ? 50 : price / 10                        | (price > 500) ⟹ discount(price) == 50 |

    Scenario: The suggestion says that the test can only find later changes
      Given the Swift file:
        """swift
        public func discount(_ price: Int) -> Int {
            guard price > 0 else { return 0 }
            return price / 10
        }
        """
      When I run "swift-infer discover --target Demo"
      Then the doubts about the guard-domain of "discount(_:)" include "it will not find a bug that exists today"

    Scenario: A check that a test couldn't repeat isn't read
      Only `initials` checks its argument itself. The others unwrap an optional, call a function that a test may not
      see, or check something they worked out first.

      Given the Swift file:
        """swift
        public func double(_ text: String) -> Int {
            guard let number = Int(text) else { return 0 }
            return number * 2
        }

        public func shout(_ text: String) -> String {
            guard hasLetters(text) else { return "" }
            return text + "!"
        }
        private func hasLetters(_ text: String) -> Bool { text.contains { $0.isLetter } }

        public func firstWord(_ text: String) -> String {
            let words = text.split(separator: " ")
            guard words.count > 1 else { return text }
            return String(words[0])
        }

        public func initials(_ text: String) -> String {
            guard text.contains(" ") else { return "" }
            return String(text.split(separator: " ").compactMap(\.first))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule         | functions      | score | tier     |
        | guard-domain | initials(_:)   | 40    | Likely   |
        | predicate    | hasLetters(_:) | 20    | Advisory |

    Scenario: A function with more than one argument isn't read
      Given the Swift file:
        """swift
        public func discount(_ price: Int) -> Int {
            guard price > 0 else { return 0 }
            return price / 10
        }

        public func discount(_ price: Int, percent: Int) -> Int {
            guard price > 0 else { return 0 }
            return price * percent / 100
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule         | functions    |
        | guard-domain | discount(_:) |

    # The rule is written `average(values) == .nan`. NaN is never equal to anything, itself included, so that is false
    # for every value, and the test that accepting writes fails on correct code. The suggestion says that it can't.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/852
    @wip
    Scenario: A function that returns NaN for no values gets a test that can pass
      Given the Swift file:
        """swift
        public func average(_ values: [Double]) -> Double {
            guard !values.isEmpty else { return .nan }
            return values.reduce(0, +) / Double(values.count)
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then the file "Tests/DemoTests/Generated/SwiftInfer/guard-domain/AverageGuardDomainTests.swift" has:
        """
        average(arg0).isNaN
        """

  Rule: A character that the code replaces everywhere is never in the result

    Scenario: A function that only replaces characters gets the rule for each
      Given the Swift file:
        """swift
        import Foundation

        public func fileName(_ title: String) -> String {
            title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                  | functions    | score | tier   |
        | rewrite-postcondition | fileName(_:) | 40    | Likely |
      And the reasons for the rewrite-postcondition of "fileName(_:)" are:
        """
        the body states it: fileName(title) contains none of "/", ":" (+40)
        """

    Scenario: A character that is put back isn't promised
      Escaping a quotation mark leaves the mark in place. Replacing two dashes by one can leave two: "---" gives "--".

      Given the Swift file:
        """swift
        import Foundation

        public func quoted(_ text: String) -> String { text.replacingOccurrences(of: "\"", with: "\\\"") }
        public func shortDashes(_ text: String) -> String { text.replacingOccurrences(of: "--", with: "-") }
        public func noTabs(_ text: String) -> String { text.replacingOccurrences(of: "\t", with: " ") }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                  | functions  |
        | rewrite-postcondition | noTabs(_:) |

    Scenario: The parts of a text that was split don't contain the separator
      Given the Swift file:
        """swift
        import Foundation

        public func tags(_ line: String) -> [String] {
            line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                  | functions | score | tier   |
        | rewrite-postcondition | tags(_:)  | 40    | Likely |
      And the reasons for the rewrite-postcondition of "tags(_:)" are:
        """
        the body states it: no element of tags(line) contains "," (+40)
        """

  Rule: A list that the code sorts comes out in that order

    Scenario: The rule names each key and its direction
      Given the Swift file:
        """swift
        public struct Player { public var name: String; public var score: Int }

        public func leaderboard(_ players: [Player]) -> [Player] {
            players.sorted { first, second in
                if first.score != second.score { return first.score > second.score }
                return first.name < second.name
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions       | score | tier   |
        | sorted-output | leaderboard(_:) | 40    | Likely |
      And the reasons for the sorted-output of "leaderboard(_:)" are:
        """
        the body sorts it: leaderboard(…) is ordered by (score ↓, name ↑) (+40)
        """

    # Swift's `sorted` may crash if its comparison answers yes for two equal values, as `<=` does. discover warns of
    # that for a function that compares, but here it finds nothing to suggest. Should it say something?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/856
    @undecided
    Scenario: Sorting with <= gets no suggestion
      Given the Swift file:
        """swift
        public struct Player { public var name: String; public var score: Int }

        public func byName(_ players: [Player]) -> [Player] { players.sorted { $0.name < $1.name } }
        public func byScore(_ players: [Player]) -> [Player] { players.sorted { $0.score <= $1.score } }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions  |
        | sorted-output | byName(_:) |

  Rule: A text that starts with a known mark gets the answer for that mark

    Scenario: A chain of checks for a mark at the start gets the rule
      Its first line is an early return too, so it gets that rule as well.

      Given the Swift file:
        """swift
        public enum Kind { case heading, quote, plain }

        public func kind(_ line: String) -> Kind {
            if line.hasPrefix("#") { return .heading }
            if line.hasPrefix(">") { return .quote }
            return .plain
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule            | functions | score | tier   |
        | marker-dispatch | kind(_:)  | 40    | Likely |
        | guard-domain    | kind(_:)  | 40    | Likely |
