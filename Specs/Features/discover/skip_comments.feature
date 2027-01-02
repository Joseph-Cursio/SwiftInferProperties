Feature: A comment in the code hides a suggestion
  Some suggestions are wrong for your code, and discover would show them on every run. Each one is printed with a
  number of its own and a comment to paste. With that comment in the code, discover leaves the suggestion out.

  # Rejecting a suggestion with `--interactive` is the other way: it is recorded in .swiftinfer/decisions.json.

  Rule: The comment hides the one suggestion whose number it has

    Scenario: The comment to paste is printed with the suggestion
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions              |
        | round-trip     | encode(_:), decode(_:) |
        | input-totality | decode(_:)             |
      And the identity of the round-trip of "encode(_:), decode(_:)" is 3184A52016D53F64
      And it says "Suppress:  // swiftinfer: skip 0x3184A52016D53F64"

    Scenario: With the comment, that suggestion is gone, and another about the same function stays
      Given the Swift file:
        """swift
        public enum Slug {
            // swiftinfer: skip 0x3184A52016D53F64
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions  |
        | input-totality | decode(_:) |

    Scenario: Two comments hide two suggestions
      Given the Swift file:
        """swift
        public enum Slug {
            // swiftinfer: skip 0x3184A52016D53F64
            // swiftinfer: skip 0xCEF02C98A2987F3B
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

    # The number is made from the name `Code`, without the type around it. The two functions are different, and the rule
    # holds for the second only. Without the comment they are printed as one suggestion. Should each have its own number?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/900
    @undecided
    Scenario: Two nested types with one name share a number, so one comment hides both suggestions
      Given the Swift file:
        """swift
        public enum Order {
            public enum Code {
                // swiftinfer: skip 0x31B0F18F909DD9B2
                public static func normalize(_ text: String) -> String { String(text.dropFirst()) }
            }
        }

        public enum Customer {
            public enum Code {
                public static func normalize(_ text: String) -> String { text.lowercased() }
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

  Rule: Small differences in how the comment is written don't matter

    Scenario Outline: `<comment>` works, <why>
      Given the Swift file:
        """swift
        public enum Slug {
            <comment>
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions  |
        | input-totality | decode(_:) |

      Examples:
        | comment                                                   | why                                  |
        | // swiftinfer: skip 3184A52016D53F64                      | as the 0x can be left out            |
        | // swiftinfer: skip 0x3184a52016d53f64                    | as the number can be in small letters |
        | // swiftinfer: skip 0x3184A52016D53F64 capitals are lost  | as a reason can follow the number    |

      # The reference says that `swiftinfer` and `skip` can be in any mix of capitals, that there can be spaces on either
      # side of the colon or none, and that anything after the number is ignored. None of these hides anything, and
      # nothing says that the comment wasn't understood.
      # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/846
      @wip
      Examples: Forms the reference promises
        | comment                                 | why                                |
        | // SwiftInfer: skip 0x3184A52016D53F64  | as `swiftinfer` can have capitals  |
        | // swiftinfer: SKIP 0x3184A52016D53F64  | as `skip` can have capitals        |
        | // swiftinfer : skip 0x3184A52016D53F64 | as a space can go before the colon |
        | // swiftinfer:skip 0x3184A52016D53F64   | as the space after it is optional  |
        | // swiftinfer: skip 0x3184A52016D53F64, as capitals are lost | as a comma can follow the number |

  Rule: The comment can be anywhere in the project's Swift code

    Scenario: In another file of the target
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      And the file "Sources/Demo/Skipped.swift":
        """swift
        // Rules that don't hold here, and why.
        // swiftinfer: skip 0x3184A52016D53F64 a slug loses its capitals
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions  |
        | input-totality | decode(_:) |

    # The guide says "anywhere in any .swift file". A comment on the same line as code hides nothing, and nothing says
    # so.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/846
    @wip
    Scenario: At the end of a line of code
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() } // swiftinfer: skip 0x3184A52016D53F64
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions  |
        | input-totality | decode(_:) |

    # The guide and the reference say that every file under Sources/ and Tests/ is searched. For a suggestion that comes
    # from the code, only the target's own folder is, and nothing says that the comment had no effect.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/846
    @wip
    Scenario Outline: In <place>
      Given the Swift file:
        """swift
        public enum Slug {
            public static func encode(_ text: String) -> String { text.uppercased() }
            public static func decode(_ text: String) -> String { text.lowercased() }
        }
        """
      And the file "<file>":
        """swift
        // swiftinfer: skip 0x3184A52016D53F64 a slug loses its capitals
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions  |
        | input-totality | decode(_:) |

      Examples:
        | place          | file                        |
        | the tests      | Tests/DemoTests/Slugs.swift |
        | another target | Sources/Shop/Shop.swift     |

    Scenario: In the tests, for a suggestion that was read from a test
      Given the Swift file:
        """swift
        public func backwards(_ items: [Int]) -> [Int] { items.reversed() }
        public func normalize(_ line: String) -> String { line.lowercased() }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        // swiftinfer: skip 0xFEC60E2593DD3BE6
        @Test func turningAroundKeepsEveryItem() {
            let items = [1, 2, 3]
            #expect(backwards(items).count == items.count)
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |

  Rule: The number stands for the rule, the function's name and types, and the type it is in, not for its code or line

    Scenario: After the function has moved and its code has changed, the comment still works
      Given the Swift file:
        """swift
        public enum Slug {
            public static func isEmpty(_ text: String) -> Bool { text.isEmpty }

            public static func decode(_ text: String) -> String { text.lowercased() }

            // swiftinfer: skip 0x3184A52016D53F64
            public static func encode(_ words: String) -> String {
                words.uppercased().replacing(" ", with: "-")
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions   |
        | input-totality | decode(_:)  |
        | predicate      | isEmpty(_:) |

    Scenario: After the function is renamed, the suggestion is back, with a new number
      Given the Swift file:
        """swift
        public struct Path: Equatable {
            var parts: [String]
            // swiftinfer: skip 0x0F72CD900ED8CEBC
            public func normalized() -> Path { Path(parts: parts.filter { $0 != "." }) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing
      When the Swift file is changed to:
        """swift
        public struct Path: Equatable {
            var parts: [String]
            // swiftinfer: skip 0x0F72CD900ED8CEBC
            public func canonicalized() -> Path { Path(parts: parts.filter { $0 != "." }) }
        }
        """
      And I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions       |
        | idempotence | canonicalized() |
      And the identity of the idempotence of "canonicalized()" is 1778A3211D52EB59

  Rule: `swift-infer drift` points out a comment whose number matches nothing

    Scenario: A comment left behind by a rename gets a warning from drift
      Given the Swift file:
        """swift
        public struct Path: Equatable {
            var parts: [String]
            // swiftinfer: skip 0x0F72CD900ED8CEBC
            public func canonicalized() -> Path { Path(parts: parts.filter { $0 != "." }) }
        }
        """
      When I run "swift-infer drift --target Demo"
      Then it says "warning: `// swiftinfer: skip 0x0F72CD900ED8CEBC` matches no suggestion"

    # The suggestion is shown as if there were no comment, and only `drift` says why. Should discover say it too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/846
    @undecided
    Scenario: discover shows the suggestion and says nothing about the comment
      Given the Swift file:
        """swift
        public struct Path: Equatable {
            var parts: [String]
            // swiftinfer: skip 0x0F72CD900ED8CEBC
            public func canonicalized() -> Path { Path(parts: parts.filter { $0 != "." }) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions       |
        | idempotence | canonicalized() |
      And it doesn't say "0F72CD900ED8CEBC"
