Feature: What a project's tests change in the list of suggestions
  `swift-infer discover` gives each suggestion a score from the function's name and type. A test that states the same
  rule raises the score, and a test that shows the rule to be false lowers it. From 40 a suggestion is Likely and is
  shown, and from 75 it is Strong. other_rules.feature says which tests are read.

  Rule: A test that states the rule adds 20

    Scenario: A suggestion that was hidden is shown once a test states its rule
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func capitalsGo() { #expect(tidy("Hello World") == "hello world") }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing
      When the file "Tests/DemoTests/DemoTests.swift" is changed to:
        """swift
        import Testing
        @testable import Demo

        @Test func tidyingTwice() {
          let text = "Hello World"
          #expect(tidy(tidy(text)) == tidy(text))
        }
        """
      And I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions | score | tier   |
        | idempotence | tidy(_:)  | 50    | Likely |
      And it says "Cross-validated by TestLifter — Tests/DemoTests/DemoTests.swift:4 `tidyingTwice` (+20)"

    Scenario: A test of one rule doesn't raise another rule of the same function
      Given the Swift file:
        """swift
        public func merge(_ first: [String], _ second: [String]) -> [String] { Set(first + second).sorted() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func eitherOrder() {
          let mine = ["red", "blue"]
          let yours = ["blue", "green"]
          #expect(merge(mine, yours) == merge(yours, mine))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | commutativity | merge(_:_:) | 90    | Strong |
        | associativity | merge(_:_:) | 70    | Likely |

  Rule: A test that shows the rule to be false takes 25 off

    Scenario: A suggestion that had little else for it goes away
      Both functions score 30 without a test. The test of `shortened` states that its rule is false.

      Given the Swift file:
        """swift
        public func shortened(_ text: String) -> String { String(text.dropLast()) }
        public func tidy(_ text: String) -> String { text.lowercased() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func shorterEachTime() {
          let text = "Hello"
          #expect(shortened(shortened(text)) != shortened(text))
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions | score | tier     |
        | idempotence | tidy(_:)  | 30    | Possible |

    # The passing test holds an example for which the rule is false, so a test of the rule could only fail. The
    # suggestion is shown all the same, because of the function's name. Its doubts say "asymmetric assertion in test
    # target" and don't name the test, though a test in favour is named. Should such a rule be hidden?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/865
    @undecided
    Scenario: A rule that a test has shown to be false is still suggested as Likely
      Given the Swift file:
        """swift
        public func merge(_ first: [String: Int], _ second: [String: Int]) -> [String: Int] {
          first.merging(second) { _, new in new }
        }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func theSecondWins() {
          let old = ["volume": 3]
          let new = ["volume": 7]
          #expect(merge(old, new) != merge(new, old))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | associativity | merge(_:_:) | 70    | Likely |
        | commutativity | merge(_:_:) | 45    | Likely |
      And the doubts about the commutativity of "merge(_:_:)" include "asymmetric assertion in test target (-25)"

    # Joining texts depends on their order, not on how they are grouped. So the test shows that `commutativity` is false
    # and says nothing against `associativity`, which is true. Today it is the other way round: `associativity` falls to
    # 45, and `commutativity` stays at 70, at the top of the list.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/862
    @wip
    Scenario: A test that shows that order matters counts against swapping, not against grouping
      Given the Swift file:
        """swift
        public func combine(_ first: String, _ second: String) -> String { first + second }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func wordsKeepTheirOrder() {
          let words = ["one", "two"]
          #expect(words.reduce("", combine) != words.reversed().reduce("", combine))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions     | score | tier   |
        | associativity | combine(_:_:) | 70    | Likely |
        | commutativity | combine(_:_:) | 45    | Likely |

  Rule: A rule that only a test suggests is listed until another test shows it to be false

    Scenario: One example that goes against it is enough
      Given the Swift file:
        """swift
        public func unique(_ numbers: [Int]) -> [Int] { Set(numbers).sorted() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func nothingToRemove() {
          let numbers = [1, 2, 3]
          #expect(unique(numbers).count == numbers.count)
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                   | functions | score | tier   |
        | invariant-preservation |           | 80    | Strong |
      When the file "Tests/DemoTests/DemoTests.swift" is changed to:
        """swift
        import Testing
        @testable import Demo

        @Test func nothingToRemove() {
          let numbers = [1, 2, 3]
          #expect(unique(numbers).count == numbers.count)
        }

        @Test func removesTheSecondOne() {
          let numbers = [1, 1, 3]
          #expect(unique(numbers).count != numbers.count)
        }
        """
      And I run "swift-infer discover --target Demo"
      Then it suggests nothing

    # The test tries one list, without repeats. The suggestion is about every list, and is false for [1, 1]. It is Strong
    # as `discover` counts 80 for any such test. The design document says 50, and Likely. Should one example be enough
    # for the highest tier?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/865
    @undecided
    Scenario: One example makes a Strong rule about every value
      Given the Swift file:
        """swift
        public func unique(_ numbers: [Int]) -> [Int] { Set(numbers).sorted() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func nothingToRemove() {
          let numbers = [1, 2, 3]
          #expect(unique(numbers).count == numbers.count)
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule                   | functions | score | tier   |
        | invariant-preservation |           | 80    | Strong |

    # The two tests are alike. `tidy` has more for it, since its type fits the rule too, and yet it scores less: 30 for
    # the type and 20 for the test, against 80 for a test alone. Should agreeing with the signature lower the score?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/865
    @undecided
    Scenario: A rule the function's type fits too scores less than one that only a test suggests
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        public func overlap(_ first: [String], _ second: [String]) -> [String] {
          first.filter(second.contains).sorted()
        }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func tidyingTwice() {
          let text = "Hello World"
          #expect(tidy(tidy(text)) == tidy(text))
        }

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
        | idempotence   | tidy(_:)  | 50    | Likely |

  Rule: A test counts for the function it calls, as it calls it

    # Only `Tag.normalize` is tested. Today `Title.normalize`, which cuts off a letter each time, goes up to 95 with it,
    # and names the test of `Tag` as its reason.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/863
    @wip
    Scenario: A test of one type's function doesn't raise another type's function of the same name
      Given the Swift file:
        """swift
        public enum Tag {
          public static func normalize(_ text: String) -> String { text.lowercased() }
        }

        public enum Title {
          public static func normalize(_ text: String) -> String { String(text.dropFirst()) }
        }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func tagTwice() {
          let text = "Swift"
          #expect(Tag.normalize(Tag.normalize(text)) == Tag.normalize(text))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier   |
        | idempotence | normalize(_:) | 95    | Strong |
        | idempotence | normalize(_:) | 75    | Strong |
      And it says:
        """
        Score:    95 (Strong)

        Why suggested:
          ✓ normalize(_:) (String) -> String — Sources/Demo/Demo.swift:2
        """

    # Today the test of `Title` takes 25 off `Tag.normalize` too, for which the rule is true, and both score 50.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/863
    @wip
    Scenario: A test against one type's function doesn't lower another type's function of the same name
      Given the Swift file:
        """swift
        public enum Tag {
          public static func normalize(_ text: String) -> String { text.lowercased() }
        }

        public enum Title {
          public static func normalize(_ text: String) -> String { String(text.dropFirst()) }
        }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func titleTwice() {
          let text = "Swift"
          #expect(Title.normalize(Title.normalize(text)) != Title.normalize(text))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier   |
        | idempotence | normalize(_:) | 75    | Strong |
        | idempotence | normalize(_:) | 50    | Likely |
      And it says:
        """
        Score:    50 (Likely)

        Why suggested:
          ✓ normalize(_:) (String) -> String — Sources/Demo/Demo.swift:6
        """

    # Today the reason is `Test body asserts lines(joined(poem)) == poem`. That isn't what the test asserts, and such a
    # call doesn't compile: `joined` needs its separator. With another separator the rule may well be false. Accepting
    # the suggestion writes no test, for want of the argument.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/864
    @wip
    Scenario: The rule keeps the other arguments that the test gives
      Given the Swift file:
        """swift
        public func joined(_ lines: [String], separator: String) -> String { lines.joined(separator: separator) }
        public func lines(_ text: String) -> [String] { text.split(separator: "\n").map(String.init) }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func thereAndBack() {
          let poem = ["Roses are red", "Violets are blue"]
          #expect(lines(joined(poem, separator: "\n")) == poem)
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it says "lines(joined(poem, separator:"

    Scenario: The tests of another target don't count, whatever their functions are called
      Given the file "Package.swift":
        """swift
        // swift-tools-version: 6.0
        import PackageDescription

        let package = Package(
          name: "Demo",
          targets: [
            .target(name: "Demo"),
            .target(name: "Labels"),
            .testTarget(name: "DemoTests", dependencies: ["Demo"]),
            .testTarget(name: "LabelsTests", dependencies: ["Labels"]),
          ]
        )
        """
      And the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        public func unquoted(_ text: String) -> String { text.filter { $0 != "'" } }
        """
      And the file "Sources/Labels/Labels.swift":
        """swift
        public func unquoted(_ text: String) -> String { text.filter { $0 != "\"" } }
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
      And the file "Tests/LabelsTests/LabelsTests.swift":
        """swift
        import Testing
        @testable import Labels

        @Test func unquotingTwice() {
          let text = "a \"label\""
          #expect(unquoted(unquoted(text)) == unquoted(text))
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions    | score | tier     |
        | idempotence | tidy(_:)     | 50    | Likely   |
        | idempotence | unquoted(_:) | 30    | Possible |

  Rule: A test that is commented out doesn't count, but one that is disabled or expected to fail can

    Scenario: A test that is commented out, or whose assertion is inside `withKnownIssue`, adds nothing
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        public func shortened(_ text: String) -> String { String(text.dropLast()) }
        public func unquoted(_ text: String) -> String { String(text.dropFirst().dropLast()) }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func tidyingTwice() {
          let text = "Hello World"
          #expect(tidy(tidy(text)) == tidy(text))
        }

        // @Test func shorteningTwice() {
        //   let text = "Hello"
        //   #expect(shortened(shortened(text)) == shortened(text))
        // }

        @Test func unquotingTwice() {
          let text = "'Hello'"
          withKnownIssue {
            #expect(unquoted(unquoted(text)) == unquoted(text))
          }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions     | score | tier     |
        | idempotence | tidy(_:)      | 50    | Likely   |
        | idempotence | shortened(_:) | 30    | Possible |
        | idempotence | unquoted(_:)  | 30    | Possible |

    # A disabled test never runs, so nothing shows that its rule holds, and here the author says it doesn't. Should it
    # count?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/865
    @undecided
    Scenario: A disabled test counts as much as one that runs
      Given the Swift file:
        """swift
        public func unquoted(_ text: String) -> String { String(text.dropFirst().dropLast()) }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test(.disabled("Takes off two more letters the second time"))
        func unquotingTwice() {
          let text = "'Hello'"
          #expect(unquoted(unquoted(text)) == unquoted(text))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions    | score | tier   |
        | idempotence | unquoted(_:) | 50    | Likely |

    # XCTest's `XCTExpectFailure` can also stand on a line of its own, as here. The test is then known to fail, and it
    # still counts in favour. Should it?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/865
    @undecided
    Scenario: A test that says in a line of its own that it will fail counts as much as one that passes
      Given the Swift file:
        """swift
        public func unquoted(_ text: String) -> String { String(text.dropFirst().dropLast()) }
        """
      And the test file:
        """swift
        import XCTest
        @testable import Demo

        final class QuoteTests: XCTestCase {
          func testUnquotingTwice() {
            XCTExpectFailure("Takes off two more letters the second time")
            let text = "'Hello'"
            XCTAssertEqual(unquoted(unquoted(text)), unquoted(text))
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions    | score | tier   |
        | idempotence | unquoted(_:) | 50    | Likely |

  Rule: Several tests of one rule give one suggestion

    Scenario: The rule is listed once, and scores the same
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

        @Test func someInCommon() {
          let mine = ["red", "blue"]
          let yours = ["blue", "green"]
          #expect(overlap(mine, yours) == overlap(yours, mine))
        }

        @Test func noneInCommon() {
          let mine = ["red"]
          let yours = ["green"]
          #expect(overlap(mine, yours) == overlap(yours, mine))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | commutativity |           | 80    | Strong |

    Scenario: Two tests of a rule that the function's type suggests add 20 once, not twice
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func tidyingAGreeting() {
          let text = "Hello World"
          #expect(tidy(tidy(text)) == tidy(text))
        }

        @Test func tidyingAName() {
          let text = "Ann"
          #expect(tidy(tidy(text)) == tidy(text))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions | score | tier   |
        | idempotence | tidy(_:)  | 50    | Likely |

    # Both tests are about the one function `overlap`. Today the reason says "Collapsed 2 suggestions over 2 DIFFERENT
    # declarations into this row — NOT corroboration", as the tests are at different places. The words expected here are
    # the ones the tool has for several sources that agree.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/867
    @wip
    Scenario: Two tests that agree about one function are said to agree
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

        @Test func someInCommon() {
          let mine = ["red", "blue"]
          let yours = ["blue", "green"]
          #expect(overlap(mine, yours) == overlap(yours, mine))
        }

        @Test func noneInCommon() {
          let mine = ["red"]
          let yours = ["green"]
          #expect(overlap(mine, yours) == overlap(yours, mine))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it says "Stated 2 times by the scan"

  Rule: Tests are looked for in the package's Tests folder, or where --test-dir says

    Scenario: --test-dir reads the tests of another folder
      Given the Swift file:
        """swift
        public func tidy(_ text: String) -> String { text.lowercased() }
        """
      And the file "Checks/TidyChecks.swift":
        """swift
        import Testing
        @testable import Demo

        @Test func tidyingTwice() {
          let text = "Hello World"
          #expect(tidy(tidy(text)) == tidy(text))
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing
      When I run "swift-infer discover --target Demo --test-dir Checks"
      Then it suggests:
        | rule        | functions | score | tier   |
        | idempotence | tidy(_:)  | 50    | Likely |

    Scenario: If the --test-dir folder isn't there, a warning says so and the Tests folder is read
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
      When I run "swift-infer discover --target Demo --test-dir Checks"
      Then it says "warning: --test-dir path 'Checks' does not exist"
      And it suggests:
        | rule        | functions | score | tier   |
        | idempotence | tidy(_:)  | 50    | Likely |
