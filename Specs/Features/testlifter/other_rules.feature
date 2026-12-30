Feature: Which other rules swift-infer reads from a test
  A test often states a rule that holds for more than the value it tries: tidying a text twice changes no more than
  tidying it once. `swift-infer discover` reads such rules from a project's tests and suggests testing them on many
  values. round_trip.feature covers the first of them, a value that is encoded and decoded.

  # A rule that the function's own signature suggests too is listed with the function. One read only from a test points
  # at the test instead, so its functions column is empty here. Only the last assertion of a test is read as a
  # rule, as in round_trip.feature. One before it can say which of two values is the larger.

  Rule: A test that states a rule about values with names is read as that rule

    Scenario: Doing it twice is the same as doing it once
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func tidyingTwice() {
          let text = "Hello World"
          #expect(tidy(tidy(text)) == tidy(text))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions | score | tier   |
        | idempotence | tidy(_:)  | 50    | Likely |

    Scenario: Swapping the two values makes no difference
      Given the Swift file:
        """swift
        public func overlap(_ first: [String], _ second: [String]) -> [String] {
          first.filter(second.contains).sorted()
        }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func eitherOrder() {
          let mine = ["red", "blue"]
          let yours = ["blue", "green"]
          #expect(overlap(mine, yours) == overlap(yours, mine))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | commutativity |           | 80    | Strong |
      And the reasons for the commutativity of "" are:
        """
        Test body asserts overlap(mine, yours) == overlap(yours, mine)
        Lifted from Tests/DemoTests/DemoTests.swift:4 `eitherOrder`
        """

    Scenario: A larger value never gives a smaller result
      The test has to say which value is the larger. A test of `fare` that leaves that out isn't read.

      Given the Swift file:
        """swift
        public func postage(_ kilos: Double) -> Int { 100 + Int(kilos * 20) }
        public func fare(_ miles: Double) -> Int { 200 + Int(miles * 30) }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func heavierCostsMore() {
          let letter = 0.02
          let parcel = 0.9
          #expect(letter < parcel)
          #expect(postage(letter) <= postage(parcel))
        }

        @Test func fartherCostsMore() {
          let near = 1.5
          let far = 9.0
          #expect(fare(near) <= fare(far))
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions   | score | tier     |
        | monotonicity | postage(_:) | 45    | Likely   |
        | monotonicity | fare(_:)    | 25    | Possible |

    Scenario: The result has as many elements as the input
      Given the Swift file:
        """swift
        public func dealt(_ cards: [Int]) -> [Int] { cards.reversed() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func noCardIsLost() {
          let cards = [7, 2, 9]
          #expect(dealt(cards).count == cards.count)
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                   | functions | score | tier   |
        | invariant-preservation |           | 80    | Strong |
      And it says "Test body asserts dealt(cards).count == cards.count"

    Scenario: Putting a list together from either end gives the same
      Given the Swift file:
        """swift
        public func larger(_ first: Int, _ second: Int) -> Int { first > second ? first : second }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func bestScore() {
          let scores = [3, 9, 4]
          #expect(scores.reduce(0, larger) == scores.reversed().reduce(0, larger))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | associativity |           | 80    | Strong |
      And it says "Test body asserts scores.reduce(0, larger) == scores.reversed().reduce(0, larger)"

    Scenario: The function agrees with another way to get the same result
      Given the Swift file:
        """swift
        public func quickSort(_ numbers: [Int]) -> [Int] {
          guard let pivot = numbers.first else { return [] }
          let rest = numbers.dropFirst()
          return quickSort(rest.filter { $0 < pivot }) + [pivot] + quickSort(rest.filter { $0 >= pivot })
        }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func agreesWithTheStandardLibrary() {
          let numbers = [3, 1, 2]
          #expect(quickSort(numbers) == numbers.sorted())
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                     | functions | score | tier   |
        | differential-equivalence |           | 80    | Strong |
      And it says "so `quickSort` is the implementation under test"

    # The test is right: whatever order the costs come in, the same is left. But `associativity` means that grouping makes
    # no difference, and it does: (100 - 1) - 2 is 97, and 100 - (1 - 2) is 101. The test that accepting it writes checks
    # the order, as the project's own test does. Should the rule have a name of its own?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/862
    @undecided
    Scenario: A test about order is called associativity, even for a function that isn't associative
      Given the Swift file:
        """swift
        public func spend(_ balance: Int, _ cost: Int) -> Int { balance - cost }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func orderOfCostsDoesNotMatter() {
          let costs = [1, 2, 3]
          #expect(costs.reduce(100, spend) == costs.reversed().reduce(100, spend))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | associativity |           | 80    | Strong |

  Rule: XCTest or Swift Testing, on one line or several, the suggestion is the same

    Scenario: XCTest gives the same suggestions as Swift Testing
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        public func postage(_ kilos: Double) -> Int { 100 + Int(kilos * 20) }
        public func overlap(_ first: [String], _ second: [String]) -> [String] {
          first.filter(second.contains).sorted()
        }
        public func dealt(_ cards: [Int]) -> [Int] { cards.reversed() }
        public func larger(_ first: Int, _ second: Int) -> Int { first > second ? first : second }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class DemoTests: XCTestCase {
          func testTidyingTwice() {
            let text = "Hello World"
            XCTAssertEqual(tidy(tidy(text)), tidy(text))
          }

          func testHeavierCostsMore() {
            let letter = 0.02
            let parcel = 0.9
            XCTAssertLessThan(letter, parcel)
            XCTAssertLessThanOrEqual(postage(letter), postage(parcel))
          }

          func testNoCardIsLost() {
            let cards = [7, 2, 9]
            XCTAssertEqual(dealt(cards).count, cards.count)
          }

          func testEitherOrder() {
            let mine = ["red", "blue"]
            let yours = ["blue", "green"]
            XCTAssertEqual(overlap(mine, yours), overlap(yours, mine))
          }

          func testBestScore() {
            let scores = [3, 9, 4]
            XCTAssertEqual(scores.reduce(0, larger), scores.reversed().reduce(0, larger))
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                   | functions   | score | tier   |
        | invariant-preservation |             | 80    | Strong |
        | commutativity          |             | 80    | Strong |
        | associativity          |             | 80    | Strong |
        | idempotence            | tidy(_:)    | 50    | Likely |
        | monotonicity           | postage(_:) | 45    | Likely |

    Scenario: The assertion can be split over lines, take its values as arguments, or be in a loop
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        public func unquoted(_ text: String) -> String { text.filter { $0 != "'" } }
        public func roundedUp(_ price: Int) -> Int { (price + 9) / 10 * 10 }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func tidyingTwice() {
          let text = "Hello World"
          let once = tidy(text)
          let twice = tidy(once)
          #expect(twice == once)
        }

        @Test(arguments: ["it's", "'quoted'"])
        func unquotingTwice(text: String) {
          #expect(unquoted(unquoted(text)) == unquoted(text))
        }

        @Test func roundingTwice() {
          for price in [1, 10, 99] {
            #expect(roundedUp(roundedUp(price)) == roundedUp(price))
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier   |
        | idempotence | tidy(_:)      | 50    | Likely |
        | idempotence | roundedUp(_:) | 50    | Likely |
        | idempotence | unquoted(_:)  | 50    | Likely |

    # The tool suggests this rule for `cleaned()` as it does for a function that takes the path. Only a test written with
    # `cleaned(cleaned(path))` is read, though, so this one adds nothing and the suggestion stays hidden, at 35. A round
    # trip and a swap are read either way.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/866
    @wip
    Scenario: The function can be a method, called on its own result
      Given the Swift file:
        """swift
        public struct Path: Equatable {
          public var parts: [String]
          public func cleaned() -> Path { Path(parts: parts.filter { !$0.isEmpty }) }
        }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func cleaningTwice() {
          let path = Path(parts: ["usr", "", "bin"])
          #expect(path.cleaned().cleaned() == path.cleaned())
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions | score | tier   |
        | idempotence | cleaned() | 55    | Likely |

    # A `for` loop is read, and these aren't. Should they be?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/866
    @undecided
    Scenario: A test whose assertion is inside an `if`, a `do` or a closure isn't read
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func tidyingTwice() {
          let text = "Hello World"
          if #available(macOS 15, *) {
            #expect(tidy(tidy(text)) == tidy(text))
          }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions | score | tier     |
        | idempotence | tidy(_:)  | 30    | Possible |

    # The design document names `#require` as an assertion the tool looks at, but reads these rules only from
    # `XCTAssertEqual` and `#expect`. The user docs just say `assert`, and nothing in the output says that two of these
    # tests were passed over. Should they be read?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/866
    @undecided
    Scenario: An equality inside XCTAssertTrue or #require isn't read
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        public func unquoted(_ text: String) -> String { text.filter { $0 != "'" } }
        public func singleSpaced(_ text: String) -> String { text.split(separator: " ").joined(separator: " ") }
        """
      And the test file:
        """swift
        import Testing
        import XCTest
        @testable import Demo

        @Test func tidyingTwice() {
          let text = "Hello World"
          #expect(tidy(tidy(text)) == tidy(text))
        }

        @Test func unquotingTwice() throws {
          let text = "it's"
          try #require(unquoted(unquoted(text)) == unquoted(text))
        }

        final class SpacingTests: XCTestCase {
          func testSpacingTwice() {
            let text = "a  b"
            XCTAssertTrue(singleSpaced(singleSpaced(text)) == singleSpaced(text))
          }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions        | score | tier     |
        | idempotence | tidy(_:)         | 50    | Likely   |
        | idempotence | unquoted(_:)     | 30    | Possible |
        | idempotence | singleSpaced(_:) | 30    | Possible |

    # A round trip is read with the value written out (round_trip.feature), and these aren't. The same test with
    # `let text = "it's"` is read. Short tests are often written this way. Should they be read?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/866
    @undecided
    Scenario: A test with its values written out in the assertion isn't read
      Given the Swift file:
        """swift
        public func unquoted(_ text: String) -> String { text.filter { $0 != "'" } }
        public func postage(_ kilos: Double) -> Int { 100 + Int(kilos * 20) }
        public func larger(_ first: Int, _ second: Int) -> Int { first > second ? first : second }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func unquotingTwice() { #expect(unquoted(unquoted("it's")) == unquoted("it's")) }
        @Test func heavierCostsMore() { #expect(postage(0.02) <= postage(0.9)) }
        @Test func eitherOrder() { #expect(larger(3, 9) == larger(9, 3)) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions    | score | tier     |
        | idempotence  | unquoted(_:) | 30    | Possible |
        | monotonicity | postage(_:)  | 25    | Possible |

    # docs/user/reference.md gives this rule's shape as `assert(a < b && f(a) <= f(b))`, in one assertion. The design
    # document has it in two, which is the only way that is read. Should one be read, or the reference corrected?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/866
    @undecided
    Scenario: Saying which value is larger in the same assertion isn't read
      Given the Swift file:
        """swift
        public func postage(_ kilos: Double) -> Int { 100 + Int(kilos * 20) }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func heavierCostsMore() {
          let letter = 0.02
          let parcel = 0.9
          #expect(letter < parcel && postage(letter) <= postage(parcel))
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions   | score | tier     |
        | monotonicity | postage(_:) | 25    | Possible |

  Rule: An equality that only looks like a rule isn't read as one

    Scenario: A different function, a different value, or a part of the list
      Only the last test states a rule. In the others the second function isn't the first one again, the second call
      has another value in it, and `firstFew` is told how many to keep.

      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        public func firstFew(_ cards: [Int], _ most: Int) -> [Int] { Array(cards.prefix(most)) }
        public func overlap(_ first: [String], _ second: [String]) -> [String] { first.filter(second.contains) }
        public func dealt(_ cards: [Int]) -> [Int] { cards.reversed() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func alreadyTidy() {
          let text = "Hello World"
          #expect(tidy(text.lowercased()) == text.lowercased())
        }

        @Test func sameColours() {
          let mine = ["red"]
          let yours = ["red", "blue"]
          let theirs = ["red", "green"]
          #expect(overlap(mine, yours) == overlap(theirs, mine))
        }

        @Test func fewCards() {
          let cards = [7, 2, 9]
          #expect(firstFew(cards, 10).count == cards.count)
        }

        @Test func noCardIsLost() {
          let cards = [7, 2, 9]
          #expect(dealt(cards).count == cards.count)
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                   | functions | score | tier   |
        | invariant-preservation |           | 80    | Strong |
      And it says "Test body asserts dealt(cards).count == cards.count"
