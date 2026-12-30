Feature: Names that promise something about the result
  Some names say what the caller can rely on: a list called `sorted` is in order, and a filter gives back only what it
  was given. discover takes such a name at its word, and suggests the promise as a rule. If the name means something
  else in a project, the rule is wrong.

  Rule: A name such as sorted or lowercased says what the result is like

    Scenario Outline: <name> promises that <promise>
      Given the Swift file:
        """swift
        public func <name>(_ value: <type>) -> <type> { value }
        """
      When I run "swift-infer discover --target Demo"
      Then the reasons for the role-postcondition of "<name>(_:)" are:
        """
        Curated role verb: '<name>' names an operation whose guarantee is known, so it owes it of its output — <promise> (+30)
        Postcondition shape: the law is asserted of the RESULT, and the predicate is supplied by the catalogue rather than read from the subject (+20)
        """

      Examples:
        | name         | type   | promise                                     |
        | sorted       | [Int]  | the result is in non-decreasing order       |
        | deduplicated | [Int]  | the result contains no duplicate element    |
        | lowercased   | String | the result contains no uppercase character  |
        | rounded      | Double | the result is integral                      |
        | escaped      | String | the result contains no unescaped occurrence |

    Scenario: An argument that changes what the name means takes the promise away
      Given the Swift file:
        """swift
        public struct Price: Equatable {
            public var amount: Double
            public func rounded(toPlaces places: Int) -> Price { self }
            public func rounded() -> Price { Price(amount: amount.rounded()) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions | score | tier   |
        | role-postcondition | rounded() | 50    | Likely |
        | role-closure       | rounded() | 50    | Likely |

    Scenario: Doing it twice is the same as once, but not for escaping
      role-closure is that rule. Escaping twice escapes the escapes: "&" becomes "&amp;" and then "&amp;amp;".

      Given the Swift file:
        """swift
        import Foundation

        public func lowercased(_ text: String) -> String { text.lowercased() }
        public func escaped(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;") }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions      | score | tier   |
        | role-postcondition | lowercased(_:) | 50    | Likely |
        | role-closure       | lowercased(_:) | 50    | Likely |
        | role-postcondition | escaped(_:)    | 50    | Likely |

    Scenario: A function named sorted gets the rule that twice is the same as once only once
      Given the Swift file:
        """swift
        public func sorted(_ scores: [Int]) -> [Int] { scores.sorted() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions  | score | tier   |
        | idempotence        | sorted(_:) | 70    | Likely |
        | role-postcondition | sorted(_:) | 50    | Likely |

    # idempotence and role-closure are the same rule. The second is meant to be left out where the first is suggested.
    # That is done for a function that takes the value, but not for a method on it: here role-closure is suggested
    # too, at 50.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/854
    @wip
    Scenario: A method named sorted gets that rule only once
      Given the Swift file:
        """swift
        public struct Scores: Equatable {
            public var points: [Int]
            public func sorted() -> Scores { Scores(points: points.sorted()) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions | score | tier   |
        | idempotence        | sorted()  | 75    | Strong |
        | role-postcondition | sorted()  | 50    | Likely |

  Rule: A filter gives back only what it was given

    Scenario: filterEnabled gets the rule, and filterThenRename, whose name says that it does more, doesn't
      The code isn't looked at. A function named `filterRenamed` with the same code gets the rule.

      Given the Swift file:
        """swift
        public struct Check: Equatable { public var name: String; public var isOn: Bool }

        public func filterEnabled(_ checks: [Check]) -> [Check] { checks.filter { $0.isOn } }
        public func filterThenRename(_ checks: [Check]) -> [Check] {
            checks.filter { $0.isOn }.map { Check(name: $0.name + "!", isOn: true) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions         | score | tier     |
        | filter-subset | filterEnabled(_:) | 35    | Possible |

  Rule: A key belongs to one case

    Scenario: The key of an enum's cases must differ, and the title needn't
      Football and soccer share a key here, so what is saved under it could be either's.

      Given the Swift file:
        """swift
        public enum Sport: CaseIterable {
            case football, soccer, tennis

            public var storageKey: String { self == .tennis ? "tennis" : "football" }
            public var title: String { self == .tennis ? "Tennis" : "Football" }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                         | functions    | score | tier     |
        | caseiterable-key-injectivity | storageKey() | 35    | Possible |

  Rule: A count is never negative, and agrees with a yes or no about the same things

    Scenario: hasItems must say the same as itemCount
      Given the Swift file:
        """swift
        public struct Cart {
            public var items: [String]
            public var itemCount: Int { items.count }
            public var hasItems: Bool { !items.isEmpty }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                | functions               | score | tier   |
        | emptiness-agreement | hasItems(), itemCount() | 45    | Likely |

    Scenario: That a count is never negative is only in the full list
      It can be: an order of 3 with 5 delivered leaves -2.

      Given the Swift file:
        """swift
        public struct Order {
            public var ordered: Int
            public var delivered: Int
            public var openCount: Int { ordered - delivered }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule                   | functions   | score | tier     |
        | measure-non-negativity | openCount() | 35    | Possible |
