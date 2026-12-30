Feature: Which functions get a monotonicity suggestion
  A function is monotonic when more in never means less out: a heavier parcel never costs less to send. `a <= b` means
  `fee(a) <= fee(b)`. `swift-infer discover` guesses this for a function of one value that returns an Int, a Double, a
  Float, a Date or a Duration (docs/user/reference.md, Templates).

  # A guess is marked Possible, and `discover` hides it unless it is run with --include-possible. Most functions here
  # take text, so that few other rules turn up.

  Rule: It is a guess, and hidden, unless there is more than a name to go on

    Scenario: Even a function with a telling name isn't shown by default
      Given the Swift file:
        """swift
        func score(_ text: String) -> Int { text.count }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

    Scenario: With --include-possible, a telling name puts it above the rest
      Given the Swift file:
        """swift
        func score(_ text: String) -> Int { text.count }
        func pageSize(_ text: String) -> Double { Double(text.count) * 0.5 }
        func fee(_ text: String) -> Int { text.count }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions    | score | tier     |
        | monotonicity | score(_:)    | 35    | Possible |
        | monotonicity | pageSize(_:) | 35    | Possible |
        | monotonicity | fee(_:)      | 25    | Possible |

    Scenario: A project can add a telling name of its own
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "monotonicityVerbs": ["fee"] }
        """
      And the Swift file:
        """swift
        func fee(_ text: String) -> Int { text.count }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions | score | tier     |
        | monotonicity | fee(_:)   | 35    | Possible |

    Scenario: A comment that says so shows it by default
      Given the Swift file:
        """swift
        /// Monotonic: a longer telegram never costs less.
        func fee(_ text: String) -> Int { 300 + text.count * 10 }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule         | functions | score | tier   |
        | monotonicity | fee(_:)   | 40    | Likely |

    Scenario: A test that compares two results in order shows it by default
      Given the Swift file:
        """swift
        func fee(_ text: String) -> Int { 300 + text.count * 10 }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func laterWordsCostMore() {
          let first = "a", second = "bb"
          #expect(first < second)
          #expect(fee(first) <= fee(second))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule         | functions | score | tier   |
        | monotonicity | fee(_:)   | 45    | Likely |

    # Each monotonicity suggestion says that this annotation "escalates to Likely". It changes nothing: the score stays
    # at 25, hidden. The annotation doesn't exist either, so a file with it doesn't compile.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/853
    @wip
    Scenario: The annotation that the suggestion advises shows it by default
      Given the Swift file:
        """swift
        import SwiftInferMacro

        @CheckProperty(.monotonic(over: String.self))
        func fee(_ text: String) -> Int { 300 + text.count * 10 }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule         | functions | tier   |
        | monotonicity | fee(_:)   | Likely |

  Rule: The result must be an Int, a Double, a Float, a Date or a Duration, by that name
    So `TimeInterval`, which is another name for Double, doesn't count.

    Scenario Outline: A function that returns <result> gets a hidden guess
      Given the Swift file:
        """swift
        import Foundation

        let start: Date = .distantPast

        func score(_ text: String) -> <result> { <value> }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions | score | tier     |
        | monotonicity | score(_:) | 35    | Possible |

      Examples:
        | result   | value                                        |
        | Int      | text.count                                   |
        | Double   | Double(text.count)                           |
        | Float    | Float(text.count)                            |
        | Date     | start.addingTimeInterval(Double(text.count)) |
        | Duration | .seconds(text.count)                         |

    # docs/user/reference.md lists String with these types. The tool leaves it out on purpose, since text that is written
    # from a value rarely keeps the value's order. Is it the docs that should change?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/889
    @undecided
    Scenario: A function that returns a String gets none
      Given the Swift file:
        """swift
        func score(_ number: Int) -> String { String(repeating: "*", count: number) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

    # `a <= b` can't be written for two parcels, so the rule can't be tested as it stands. The doubts don't say so.
    # Should the type that goes in have to be Comparable too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/856
    @undecided
    Scenario: A function of parcels, which have no order, gets one
      Given the Swift file:
        """swift
        struct Parcel: Equatable { var grams: Int }

        func score(_ parcel: Parcel) -> Int { parcel.grams / 10 }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions | score | tier     |
        | monotonicity | score(_:) | 35    | Possible |

  Rule: A name that says the result jumps about rules it out

    Scenario: A hash or a sine gets none, and a square root does
      Given the Swift file:
        """swift
        import Foundation

        func hashValue(of text: String) -> Int { text.unicodeScalars.reduce(7) { $0 &* 31 &+ Int($1.value) } }
        func sin(degrees: Float) -> Double { Foundation.sin(Double(degrees) * .pi / 180) }
        func sqrt(whole: Float) -> Double { Double(whole).squareRoot() }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions    | score | tier     |
        | monotonicity | sqrt(whole:) | 25    | Possible |
