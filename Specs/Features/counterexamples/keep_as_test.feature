Feature: Keeping an input that broke a rule as a test
  A generated test that fails prints the input that broke the rule. `swift-infer convert-counterexample` writes a small
  test of that one input, so that the bug stays fixed once it is. Most scenarios are about `Slug.encode` and
  `Slug.decode`: decoding should give back what was encoded, and for "Ab" it doesn't.

  # The command doesn't read the project's code, so what it writes depends only on what it is told.

  Rule: The input becomes a test of its own

    Scenario: The test checks the rule for that input
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run 'swift-infer convert-counterexample --template round-trip --callee Slug.encode --reverse-callee Slug.decode --type String --counterexample "Ab"'
      Then it changes these files:
        | file                                                                        | change |
        | Tests/Generated/SwiftInfer/round-trip/Slug.encode_regression_D050F5A3.swift | new    |
      And the file "Tests/Generated/SwiftInfer/round-trip/Slug.encode_regression_D050F5A3.swift" has:
        """
        import Testing

        @Test func encode_decode_roundTrip_regression_D050F5A3() {
            let value: String = "Ab"
            #expect(Slug.decode(Slug.encode(value)) == value)
        }
        """

    Scenario: The same input again leaves the file as it was, and another input gets a file of its own
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run 'swift-infer convert-counterexample --template round-trip --callee Slug.encode --reverse-callee Slug.decode --type String --counterexample "Ab"'
      And I run 'swift-infer convert-counterexample --template round-trip --callee Slug.encode --reverse-callee Slug.decode --type String --counterexample "Ab"'
      Then it exits with 0
      And it changes no file
      When I run 'swift-infer convert-counterexample --template round-trip --callee Slug.encode --reverse-callee Slug.decode --type String --counterexample "X"'
      Then it changes these files:
        | file                                                                        | change |
        | Tests/Generated/SwiftInfer/round-trip/Slug.encode_regression_DE9E4020.swift | new    |

    # The folder is in no test target, so `swift test` doesn't run the file there.
    Scenario: The file says that it does nothing until it is moved into a test target
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run 'swift-infer convert-counterexample --template round-trip --callee Slug.encode --reverse-callee Slug.decode --type String --counterexample "Ab"'
      Then the file "Tests/Generated/SwiftInfer/round-trip/Slug.encode_regression_D050F5A3.swift" has:
        """
        // NOT COMPILED WHERE IT SITS.
        """

  Rule: A rule about two values takes both of them as the input

    Scenario: The two values of a merge are given as a pair
      Given the Swift file:
        """swift
        public func longest(_ first: String, _ second: String) -> String { first.count >= second.count ? first : second }
        """
      When I run 'swift-infer convert-counterexample --template commutativity --callee longest --type String --counterexample ("a","b")'
      Then the file "Tests/Generated/SwiftInfer/commutativity/longest_regression_3C175B00.swift" has:
        """
            let pair: (String, String) = ("a","b")
            #expect(longest(pair.0, pair.1) == longest(pair.1, pair.0))
        """

    # docs/user/reference.md calls `--type` the "type of the counterexample value". For a pair that is (String,String),
    # but the command wants the type of one half. Given the type of the pair, it writes a test that doesn't compile.
    # Should it take that type, or should the reference say what to give?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/887
    @undecided
    Scenario: Given the type of the whole pair, the test expects a pair of pairs
      Given the Swift file:
        """swift
        public func longest(_ first: String, _ second: String) -> String { first.count >= second.count ? first : second }
        """
      When I run 'swift-infer convert-counterexample --template commutativity --callee longest --type (String,String) --counterexample ("a","b")'
      Then it exits with 0
      And the file "Tests/Generated/SwiftInfer/commutativity/longest_regression_3C175B00.swift" has:
        """
            let pair: ((String,String), (String,String)) = ("a","b")
        """

    Scenario: A method that takes a value gets it from `--operand`
      Given the Swift file:
        """swift
        public struct Tags: Equatable {
            public var names: [String]
            public func adding(_ other: Tags) -> Tags { Tags(names: names + other.names) }
        }
        """
      When I run 'swift-infer convert-counterexample --template idempotence --callee adding(_:) --type Tags --counterexample Tags(names:["a"]) --operand Tags(names:["b"])'
      Then the file "Tests/Generated/SwiftInfer/idempotence/adding_regression_7E264E96.swift" has:
        """
            let value: Tags = Tags(names:["a"])
            let operand: Tags = Tags(names:["b"])
            #expect(value.adding(operand).adding(operand) == value.adding(operand))
        """

  Rule: The value that should change nothing is given with `--identity-element`

    Scenario: The name of a constant of the type is enough
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static let empty: Tally = Tally(votes: 1)
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        """
      When I run "swift-infer convert-counterexample --template identity-element --callee Tally.merge --type Tally --counterexample Tally(votes:4) --identity-element empty"
      Then the file "Tests/Generated/SwiftInfer/identity-element/Tally.merge_regression_A4C919DB.swift" has:
        """
            let value: Tally = Tally(votes:4)
            #expect(Tally.merge(value, Tally.empty) == value && Tally.merge(Tally.empty, value) == value)
        """

    # docs/user/reference.md says it is a Swift expression, and the command's own help gives 'IntSet.empty' as the
    # example. Today the type's name is put in front of whatever is given: `Tally.empty` becomes `Tally.Tally.empty`,
    # and `0` becomes `Int.0`. The test doesn't compile, and the command says "Wrote" and exits with 0. A bare `empty`
    # should go on working, as above.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/887
    @wip
    Scenario Outline: The expression `<given>` is written into the test as it is
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static let empty: Tally = Tally(votes: 1)
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        public func add(_ first: Int, _ second: Int) -> Int { first + second + 1 }
        """
      When I run "swift-infer convert-counterexample --template identity-element --callee <callee> --type <type> --counterexample <input> --identity-element <given>"
      Then the file "Tests/Generated/SwiftInfer/identity-element/<callee>_regression_<hash>.swift" has:
        """
            #expect(<callee>(value, <given>) == value && <callee>(<given>, value) == value)
        """

      Examples:
        | callee      | type  | input          | given       | hash     |
        | Tally.merge | Tally | Tally(votes:4) | Tally.empty | A4C919DB |
        | add         | Int   | 4              | 0           | 4B227777 |

  Rule: A command that lacks something is refused, and writes nothing

    Scenario Outline: A test of `<rule>` needs `<option>`
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer convert-counterexample --template <rule> --callee Slug.normalize --type String --counterexample text"
      Then it exits with 64
      And it says "<option> is required for --template '<rule>'"
      And it changes no file

      Examples:
        | rule                   | option                |
        | round-trip             | --reverse-callee      |
        | inverse-pair           | --reverse-callee      |
        | identity-element       | --identity-element    |
        | invariant-preservation | --invariant-keypath   |
        | count-invariance       | --reduce-element-type |

    Scenario: A rule the command doesn't know is answered with those it does
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer convert-counterexample --template idempotent --callee Slug.normalize --type String --counterexample text"
      Then it exits with 64
      And it says "unknown --template 'idempotent'; valid: idempotence, round-trip, monotonicity, invariant-preservation, commutativity, associativity, identity-element, inverse-pair, count-invariance, reduce-equivalence"
      And it changes no file
