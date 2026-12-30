Feature: Notes on how a project's tests choose their values
  Some tests say nothing about a rule, and still show how to choose values for one. `swift-infer discover` prints a note
  about two such habits, with the tier Advisory: tests that sort values into kinds, and tests that only ever give a
  function what another one made. A note suggests a generator, which is what makes values for a test.

  # A function that answers yes or no also gets a `predicate` suggestion, whatever the tests say, unless it can throw. So
  # most of the tables have one.

  Rule: Three tests or more of each kind, named for it, give a note about the kinds

    Scenario: Three tests with Pass in their names, and three with Fail
      Given the Swift file:
        """swift
        public func passes(_ mark: Int) -> Bool { mark > 40 }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class MarkTests: XCTestCase {
          func testPassAtLimit() { XCTAssertTrue(passes(41)) }
          func testPassHalf() { XCTAssertTrue(passes(50)) }
          func testPassFull() { XCTAssertTrue(passes(100)) }
          func testFailAtLimit() { XCTAssertFalse(passes(40)) }
          func testFailLow() { XCTAssertFalse(passes(12)) }
          func testFailZero() { XCTAssertFalse(passes(0)) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule              | functions  | score | tier     |
        | equivalence-class |            | 80    | Advisory |
        | predicate         | passes(_:) | 20    | Possible |
      And it says "3 sites named Pass* assert passes(x) is true"
      And it says "3 sites named Fail* assert passes(x) is false"
      And it says "Suggested generator for Pass class: Gen<Int>.gen().filter(passes)"
      And it says "Suggested generator for Fail class: Gen<Int>.gen().filter { !passes($0) }"

    # The lines below it say Pass and Fail, but the first line of the note says `partitions Valid/Invalid`, whichever
    # pair of words the tests use.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/867
    @wip
    Scenario: The note names the two kinds by the tests' own words
      Given the Swift file:
        """swift
        public func passes(_ mark: Int) -> Bool { mark > 40 }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class MarkTests: XCTestCase {
          func testPassAtLimit() { XCTAssertTrue(passes(41)) }
          func testPassHalf() { XCTAssertTrue(passes(50)) }
          func testPassFull() { XCTAssertTrue(passes(100)) }
          func testFailAtLimit() { XCTAssertFalse(passes(40)) }
          func testFailLow() { XCTAssertFalse(passes(12)) }
          func testFailZero() { XCTAssertFalse(passes(0)) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it says "Predicate passes(_: Int) -> Bool partitions Pass/Fail across the test corpus"

    Scenario: Two tests of one kind are too few
      Given the Swift file:
        """swift
        public func passes(_ mark: Int) -> Bool { mark > 40 }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class MarkTests: XCTestCase {
          func testPassAtLimit() { XCTAssertTrue(passes(41)) }
          func testPassHalf() { XCTAssertTrue(passes(50)) }
          func testPassFull() { XCTAssertTrue(passes(100)) }
          func testFailAtLimit() { XCTAssertFalse(passes(40)) }
          func testFailLow() { XCTAssertFalse(passes(12)) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions  | score | tier     |
        | predicate | passes(_:) | 20    | Possible |

    Scenario: One test that says the opposite of its name is enough for no note
      `testPassNarrowly` is about a mark that fails.

      Given the Swift file:
        """swift
        public func passes(_ mark: Int) -> Bool { mark > 40 }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class MarkTests: XCTestCase {
          func testPassAtLimit() { XCTAssertTrue(passes(41)) }
          func testPassHalf() { XCTAssertTrue(passes(50)) }
          func testPassFull() { XCTAssertTrue(passes(100)) }
          func testPassNarrowly() { XCTAssertFalse(passes(39)) }
          func testFailAtLimit() { XCTAssertFalse(passes(40)) }
          func testFailLow() { XCTAssertFalse(passes(12)) }
          func testFailZero() { XCTAssertFalse(passes(0)) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions  | score | tier     |
        | predicate | passes(_:) | 20    | Possible |

    # A Swift Testing test needs no `test` in front, so its name starts with a small letter. Today only `Valid` with a
    # capital is seen, as in `testValidShort`, and there is no note. The words of `markerSets`, below, are found either
    # way.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/867
    @wip
    Scenario: Names that start with the word count too, as Swift Testing's do
      Given the Swift file:
        """swift
        public func isValid(_ name: String) -> Bool { name.contains { $0 != " " } }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func validShort() { #expect(isValid("a")) }
        @Test func validLong() { #expect(isValid("abcdefgh")) }
        @Test func validWithSpace() { #expect(isValid("a b")) }
        @Test func invalidEmpty() { #expect(!isValid("")) }
        @Test func invalidSpace() { #expect(!isValid(" ")) }
        @Test func invalidSpaces() { #expect(!isValid("   ")) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule              | functions   | score | tier     |
        | equivalence-class |             | 80    | Advisory |
        | predicate         | isValid(_:) | 20    | Possible |

    # The tests try three values of each kind, as above, but there are only two tests. Tests are often written this way,
    # or given their values as arguments, which counts as one test too. The user guide speaks of sets of inputs, and the
    # reference of three sites. Should the values be counted, and not the tests?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/867
    @undecided
    Scenario: Three values in one test count as one
      Given the Swift file:
        """swift
        public func passes(_ mark: Int) -> Bool { mark > 40 }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class MarkTests: XCTestCase {
          func testPass() {
            XCTAssertTrue(passes(41))
            XCTAssertTrue(passes(50))
            XCTAssertTrue(passes(100))
          }

          func testFail() {
            XCTAssertFalse(passes(40))
            XCTAssertFalse(passes(12))
            XCTAssertFalse(passes(0))
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions  | score | tier     |
        | predicate | passes(_:) | 20    | Possible |

    Scenario: A function that can throw gets the note, but no generator
      Given the Swift file:
        """swift
        public struct NoMark: Error {}
        public func passes(_ mark: Int) throws -> Bool {
          guard mark >= 0 else { throw NoMark() }
          return mark > 40
        }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class MarkTests: XCTestCase {
          func testPassAtLimit() throws { XCTAssertTrue(try passes(41)) }
          func testPassHalf() throws { XCTAssertTrue(try passes(50)) }
          func testPassFull() throws { XCTAssertTrue(try passes(100)) }
          func testFailAtLimit() throws { XCTAssertFalse(try passes(40)) }
          func testFailLow() throws { XCTAssertFalse(try passes(12)) }
          func testFailZero() throws { XCTAssertFalse(try passes(0)) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule              | functions | score | tier     |
        | equivalence-class |           | 80    | Advisory |
      And it says "Generator narrowing skipped: predicate throws"

    Scenario: A project can name more than two kinds of its own
      Each test's name has one of the words, and the function's answer is the case of that name.

      Given the Swift file:
        """swift
        public enum Size { case small, medium, large }
        public func size(ofGrams grams: Int) -> Size { grams < 100 ? .small : grams < 500 ? .medium : .large }
        """
      And the file ".swiftinfer/vocabulary.json":
        """json
        { "markerSets": [{ "name": "ParcelSize", "markers": ["Small", "Medium", "Large"] }] }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func smallLetter() { #expect(size(ofGrams: 20) == .small) }
        @Test func smallCard() { #expect(size(ofGrams: 30) == .small) }
        @Test func smallAtLimit() { #expect(size(ofGrams: 99) == .small) }
        @Test func mediumAtStart() { #expect(size(ofGrams: 100) == .medium) }
        @Test func mediumBook() { #expect(size(ofGrams: 300) == .medium) }
        @Test func mediumAtLimit() { #expect(size(ofGrams: 499) == .medium) }
        @Test func largeAtStart() { #expect(size(ofGrams: 500) == .large) }
        @Test func largeBox() { #expect(size(ofGrams: 2_000) == .large) }
        @Test func largeCrate() { #expect(size(ofGrams: 20_000) == .large) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule              | functions | score | tier     |
        | equivalence-class |           | 80    | Advisory |
      And it says "partitions ParcelSize across the test corpus"
      And it says "3 sites named Medium* assert size(x) == .medium"
      And it says "disjunction over 3 buckets covers every case of Size"

  Rule: Three calls or more that all give a function what another one made give a note about the pair

    Scenario: Every test of validate gives it what format made
      Given the Swift file:
        """swift
        public func format(_ cents: Int) -> String { "\(cents / 100).\(cents % 100)" }
        public func validate(_ price: String) -> Bool { price.contains(".") }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func cheap() { #expect(validate(format(5))) }
        @Test func dear() { #expect(validate(format(120_000))) }
        @Test func whole() { #expect(validate(format(300))) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                    | functions    | score | tier     |
        | consumer-producer-chain |              | 80    | Advisory |
        | predicate               | validate(_:) | 20    | Possible |
      And it says "every observed call to validate(_:) received format(_:) output as its argument"

    # `format` takes an Int, so what makes its values is a generator of Ints. Today the note says
    # `Gen<String>.map(format)`, which can't compile: String is what `format` gives back.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/867
    @wip
    Scenario: The suggested generator makes the values that the first function takes
      Given the Swift file:
        """swift
        public func format(_ cents: Int) -> String { "\(cents / 100).\(cents % 100)" }
        public func validate(_ price: String) -> Bool { price.contains(".") }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func cheap() { #expect(validate(format(5))) }
        @Test func dear() { #expect(validate(format(120_000))) }
        @Test func whole() { #expect(validate(format(300))) }
        """
      When I run "swift-infer discover --target Demo"
      Then it says "Suggested narrowed generator: Gen<Int>.map(format)"

    Scenario: One call with a value from elsewhere is enough for no note
      Given the Swift file:
        """swift
        public func format(_ cents: Int) -> String { "\(cents / 100).\(cents % 100)" }
        public func validate(_ price: String) -> Bool { price.contains(".") }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func cheap() { #expect(validate(format(5))) }
        @Test func dear() { #expect(validate(format(120_000))) }
        @Test func whole() { #expect(validate(format(300))) }
        @Test func noPoint() { #expect(!validate("12")) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions    | score | tier     |
        | predicate | validate(_:) | 20    | Possible |

    Scenario: Two calls are too few
      Given the Swift file:
        """swift
        public func format(_ cents: Int) -> String { "\(cents / 100).\(cents % 100)" }
        public func validate(_ price: String) -> Bool { price.contains(".") }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func cheap() { #expect(validate(format(5))) }
        @Test func dear() { #expect(validate(format(120_000))) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions    | score | tier     |
        | predicate | validate(_:) | 20    | Possible |

    Scenario: Tests that decode what was encoded suggest that rule, and no note
      Given the Swift file:
        """swift
        public struct Point: Equatable { public var across, down: Int }
        public func encode(_ point: Point) -> [Int] { [point.across, point.down] }
        public func decode(_ numbers: [Int]) -> Point { Point(across: numbers[0], down: numbers[1]) }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func start() {
          let point = Point(across: 0, down: 0)
          #expect(decode(encode(point)) == point)
        }

        @Test func right() {
          let point = Point(across: 5, down: 0)
          #expect(decode(encode(point)) == point)
        }

        @Test func below() {
          let point = Point(across: 0, down: 7)
          #expect(decode(encode(point)) == point)
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions              | score | tier   |
        | round-trip | encode(_:), decode(_:) | 90    | Strong |

  Rule: Accepting a note writes comments, not a test

    Scenario: The note about two kinds goes to a file of its own
      The answers are for the note and for the `predicate` suggestion.

      Given the Swift file:
        """swift
        public func passes(_ mark: Int) -> Bool { mark > 40 }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class MarkTests: XCTestCase {
          func testPassAtLimit() { XCTAssertTrue(passes(41)) }
          func testPassHalf() { XCTAssertTrue(passes(50)) }
          func testPassFull() { XCTAssertTrue(passes(100)) }
          func testFailAtLimit() { XCTAssertFalse(passes(40)) }
          func testFailLow() { XCTAssertFalse(passes(12)) }
          func testFailZero() { XCTAssertFalse(passes(0)) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, s"
      Then it changes these files:
        | file                                                                                   | change |
        | .swiftinfer/decisions.json                                                             | new    |
        | Tests/DemoTests/Generated/SwiftInfer/equivalence-class/EquivalenceClasses_passes.swift | new    |
      And the file "Tests/DemoTests/Generated/SwiftInfer/equivalence-class/EquivalenceClasses_passes.swift" has:
        """
        // Suggested generator for Pass class: Gen<Int>.gen().filter(passes)
        // Suggested generator for Fail class: Gen<Int>.gen().filter { !passes($0) }
        """
      And the file "Tests/DemoTests/Generated/SwiftInfer/equivalence-class/EquivalenceClasses_passes.swift" doesn't have "@Test"

    # The guide and the reference both name the folder `consumer-producer-chain`, after the rule. Today it is
    # `consumer-producer`.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/867
    @wip
    Scenario: The note about a pair of functions goes to a folder named for its rule
      Given the Swift file:
        """swift
        public func format(_ cents: Int) -> String { "\(cents / 100).\(cents % 100)" }
        public func validate(_ price: String) -> Bool { price.contains(".") }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func cheap() { #expect(validate(format(5))) }
        @Test func dear() { #expect(validate(format(120_000))) }
        @Test func whole() { #expect(validate(format(300))) }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, s"
      Then it changes these files:
        | file                                                                               | change |
        | .swiftinfer/decisions.json                                                         | new    |
        | Tests/DemoTests/Generated/SwiftInfer/consumer-producer-chain/validate_format.swift | new    |
