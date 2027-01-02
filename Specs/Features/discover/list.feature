# Living documentation of what `swift-infer discover` shows, run as tests by InferSpecs: see Specs/README.md.

Feature: discover lists the rules a target's functions may keep
  A property test checks a rule, such as "decoding gives back what was encoded", on many made-up values. swift-infer
  discover --target Demo reads the code in Sources/Demo and suggests rules that look worth testing. It only reads the
  code: it runs nothing and changes nothing.

  # Which functions get which rule, and what tests add to it, is in the features of templates/ and testlifter/.

  Rule: Each suggestion names a rule and its functions, and says what speaks for it and against it

    Scenario: Two functions that may undo each other, and one that reads text
      `round-trip` says that decoding gives back what was encoded. `input-totality` says that no text makes `decode`
      crash.

      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions              | score | tier     |
        | round-trip     | encode(_:), decode(_:) | 75    | Strong   |
        | input-totality | decode(_:)             | 30    | Possible |

    Scenario: The points beside the reasons add up to the score
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then the reasons for the round-trip of "encode(_:), decode(_:)" are:
        """
        Type-symmetry signature: String -> String ↔ String -> String (+30)
        Curated inverse name pair: encode/decode (+40)
        Value-semantic carrier (Slug) — algebraic property is well-defined under aliasing (+5)
        """

    # The rule is false here: "Hello" comes back as "hello".
    Scenario: A suggestion that rests on names warns that correct code may break the rule
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then the doubts about the round-trip of "encode(_:), decode(_:)" include "a CORRECT implementation can fail it"

  Rule: The highest score comes first, wherever the function is

    Scenario: Three functions, the least likely first in the file
      Given the Swift file:
        """swift
        public func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

        public func normalize(_ line: String) -> String { line.lowercased() }

        public struct Path: Equatable {
            var parts: [String]
            public func normalized() -> Path { Path(parts: parts.filter { $0 != "." }) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier     |
        | idempotence | normalized()  | 75    | Strong   |
        | idempotence | normalize(_:) | 70    | Likely   |
        | predicate   | isBlank(_:)   | 20    | Possible |

  Rule: A guess that scores below 40 is hidden unless you ask for it

    Scenario: A function whose name says nothing gets no suggestion, though its rule is true
      Rounding a price twice is the same as rounding it once, but nothing in the name `wholeEuros` hints at it.

      Given the Swift file:
        """swift
        public func wholeEuros(_ cents: Int) -> Int { cents / 100 * 100 }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

    Scenario: `--include-possible` shows the hidden ones
      Given the Swift file:
        """swift
        public func wholeEuros(_ cents: Int) -> Int { cents / 100 * 100 }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions      | score | tier     |
        | idempotence  | wholeEuros(_:) | 30    | Possible |
        | monotonicity | wholeEuros(_:) | 25    | Possible |

    # Someone whose functions have ordinary names sees a short list, or "0 suggestions.", and isn't told that there are
    # more or which flag shows them. Should the output say how many are hidden?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/845
    @undecided
    Scenario: Nothing says that suggestions were hidden
      Given the Swift file:
        """swift
        public func wholeEuros(_ cents: Int) -> Int { cents / 100 * 100 }
        """
      When I run "swift-infer discover --target Demo"
      Then it says "0 suggestions."
      And it doesn't say "possible"

    # `discover --help` says this. The guide and the reference say that every Possible suggestion is hidden.
    Scenario: A rule that all correct code keeps is shown however low it scores
      Whatever they are for, a function that reads text shouldn't crash on any text, and a yes-or-no question should
      always get an answer.

      Given the Swift file:
        """swift
        public func parse(_ line: String) -> Int { Int(line) ?? 0 }
        public func isBlank(_ line: String) -> Bool { line.isEmpty }
        """
      When I run "swift-infer discover --target Demo --no-include-possible"
      Then it suggests:
        | rule           | functions   | score | tier     |
        | input-totality | parse(_:)   | 30    | Possible |
        | predicate      | isBlank(_:) | 20    | Possible |

  Rule: `--stats-only` counts the suggestions that would be shown, and leaves out the rest of the text

    Scenario: A count for each rule and tier, in the order of the alphabet
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
            public static func trimmed(_ text: String) -> String { text }
            public static func shout(_ text: String) -> String { text + "!" }
        }
        """
      When I run "swift-infer discover --target Demo --stats-only"
      Then it doesn't say "Why suggested"
      And it says:
        """
        3 suggestions across 3 templates.
          idempotence:       1 (1 Strong)
          input-totality:    1 (1 Possible)
          round-trip:        1 (1 Strong)
        """

    Scenario: With `--include-possible` the hidden ones are counted too
      Given the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        public func loud(_ line: String) -> String { line.uppercased() }
        """
      When I run "swift-infer discover --target Demo --stats-only --include-possible"
      Then it says:
        """
        2 suggestions across 1 template.
          idempotence:    2 (1 Likely, 1 Possible)
        """

  Rule: A doc comment that states a rule is listed after the suggestions, as something to test

    Scenario: A comment with a word such as "Returns" or "never" is listed, and one without such a word isn't
      Given the Swift file:
        """swift
        /// Returns the larger of the two, never less than either.
        public func larger(_ one: Int, _ two: Int) -> Int { one > two ? one : two }

        /// Adds the two up.
        public func total(_ one: Int, _ two: Int) -> Int { one + two }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing
      And it says "Reference definitions from docstrings (1 function):"
      And it says "Returns the larger of the two, never less than either."

  Rule: It reads the target you name, or says why it can't

    Scenario: Other targets are left out
      Given the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        """
      And the file "Sources/Shop/Shop.swift":
        """swift
        public func isFree(_ cents: Int) -> Bool { cents == 0 }
        """
      When I run "swift-infer discover --target Shop"
      Then it suggests:
        | rule      | functions  |
        | predicate | isFree(_:) |

    # The reference calls `--target` required.
    Scenario: Without `--target`, all of Sources is read
      Given the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        """
      And the file "Sources/Shop/Shop.swift":
        """swift
        public func isFree(_ cents: Int) -> Bool { cents == 0 }
        """
      When I run "swift-infer discover"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |
        | predicate   | isFree(_:)    |
      And it says "no --target/--sources given; scanning all of Sources/ (2 modules"

    Scenario: `--sources` reads any folder, such as an app's in an Xcode project
      Given the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        """
      And the file "ShopApp/Cart.swift":
        """swift
        func isFree(_ cents: Int) -> Bool { cents == 0 }
        """
      When I run "swift-infer discover --sources ShopApp"
      Then it suggests:
        | rule      | functions  |
        | predicate | isFree(_:) |

    Scenario: A target that isn't there is an error that lists the ones that are
      Given the Swift file:
        """swift
        public func normalize(_ line: String) -> String { line.lowercased() }
        """
      And the file "Sources/Shop/Shop.swift":
        """swift
        public func isFree(_ cents: Int) -> Bool { cents == 0 }
        """
      When I run "swift-infer discover --target Dmeo"
      Then it exits with 64
      And it says "Available target(s): Demo, Shop."

    Scenario: A target with no Swift file in it gets a warning, not an error
      Given the file "Sources/Shop/README.md":
        """
        The shop, to be written.
        """
      When I run "swift-infer discover --target Shop"
      Then it exits with 0
      And it says "warning: scanned 0 Swift files in Sources/Shop"
      And it says "0 suggestions."

  Rule: Looking changes nothing, and looking twice shows the same

    Scenario: Two runs on the same code
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
            public static func trimmed(_ text: String) -> String { text }
            public static func isEmpty(_ text: String) -> Bool { text.isEmpty }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it says "[Suggestion]"
      And it changes no file
      And running it again prints the same
