Feature: Which functions get an idempotence suggestion
  A function is idempotent when doing it twice does no more than doing it once: `f(f(x)) == f(x)`. `swift-infer
  discover` suggests that law for a function whose signature lets it be stated. The function's name, its type and its
  body then raise or lower the score, or veto the suggestion (docs/SwiftInferProperties PRD v1.0.md, §5.2).

  # A suggestion listed here as Possible is one `discover` shows only with `--include-possible`: see
  # scoring/tiers.feature. Tests that already state the law raise the score too, and no scenario here covers that.

  Rule: The function must give back the type it takes

    Scenario: A signature that fits is Possible on its own
      Given the Swift file:
        """swift
        func tidy(_ text: String) -> String { text.lowercased() }
        func length(_ text: String) -> Int { text.count }
        func join(_ first: String, _ second: String) -> String { first + second }
        func clear(_ text: inout String) { text = "" }
        """
      Then these functions get an idempotence suggestion:
        | function | score | tier     |
        | tidy(_:) | 30    | Possible |

    Scenario: A method can take and give back the value it is called on
      A struct adds 5: its copies are values of their own. A static function has no value to be called on.

      Given the Swift file:
        """swift
        struct Path: Equatable {
          var parts: [String]
          func cleaned() -> Path { Path(parts: parts.filter { !$0.isEmpty }) }
          static func root() -> Path { Path(parts: []) }
        }
        """
      Then these functions get an idempotence suggestion:
        | function  | score | tier     |
        | cleaned() | 35    | Possible |
      And the signals behind "cleaned()" are:
        | signal                  | weight |
        | type symmetry signature | +30    |
        | value semantic carrier  | +5     |

    # The PRD's §4.1 takes 20 off a mutating function for its side effect. Nothing gives that signal
    # (docs/user/reference.md calls `sideEffectPenalty` reserved), and a struct's own mutating method gets 10 more.
    Scenario: A mutating method of a struct counts as one that gives back the changed value
      Given the Swift file:
        """swift
        struct Path: Equatable {
          var parts: [String]
          mutating func normalize() { parts = parts.filter { !$0.isEmpty } }
        }
        """
      Then these functions get an idempotence suggestion:
        | function         | score | tier   |
        | Path.normalize() | 85    | Strong |
      And the signals behind "Path.normalize()" are:
        | signal                  | weight |
        | type symmetry signature | +30    |
        | exact name match        | +40    |
        | value semantic carrier  | +5     |
        | lifted from mutation    | +10    |

  Rule: A name that says the work is done once raises the score

    # The PRD lists only the first form of each verb.
    Scenario Outline: `<verb>` and `<participle>` are curated verbs
      Given the Swift file:
        """swift
        func <verb>(_ text: String) -> String { text }
        func <participle>(_ text: String) -> String { text }
        """
      Then these functions get an idempotence suggestion:
        | function         | score | tier   |
        | <verb>(_:)       | 70    | Likely |
        | <participle>(_:) | 70    | Likely |

      Examples:
        | verb         | participle    |
        | normalize    | normalized    |
        | canonicalize | canonicalized |
        | trim         | trimmed       |
        | flatten      | flattened     |
        | sort         | sorted        |
        | deduplicate  | deduplicated  |
        | sanitize     | sanitized     |
        | format       | formatted     |

    Scenario: The verb must be the whole name
      Given the Swift file:
        """swift
        func normalizeSpaces(_ text: String) -> String { text }
        """
      Then these functions get an idempotence suggestion:
        | function            | score | tier     |
        | normalizeSpaces(_:) | 30    | Possible |

    Scenario: A verb of the project's own counts as much
      Given the project's vocabulary has the idempotence verb "tidy"
      And the Swift file:
        """swift
        func tidy(_ text: String) -> String { text }
        """
      Then these functions get an idempotence suggestion:
        | function | score | tier   |
        | tidy(_:) | 70    | Likely |

    Scenario: A name can't make up for a signature that doesn't fit
      Given the Swift file:
        """swift
        func flatten(_ rows: [[Int]]) -> [Int] { rows.flatMap { $0 } }
        """
      Then no function gets an idempotence suggestion

    Scenario: The kind of type decides whether a name and a signature are Strong
      Given the Swift file:
        """swift
        struct Path: Equatable {
          var parts: [String]
          func normalized() -> Path { self }
        }

        class Document: Equatable {
          var parts: [String] = []
          func normalized() -> Document { self }
          static func == (one: Document, other: Document) -> Bool { one.parts == other.parts }
        }
        """
      Then these functions get an idempotence suggestion:
        | function     | score | tier   |
        | normalized() | 75    | Strong |
        | normalized() | 60    | Likely |

  Rule: A body or a name that makes the law false vetoes the suggestion, however well the rest fits

    Scenario: The body asks for something new each time
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text + UUID().uuidString }
        func sanitize(_ date: Date) -> Date { Date() }
        func flatten(_ number: Int) -> Int { number + Int.random(in: 0...1) }
        func trimmed(_ text: String) throws -> String { text + UUID().uuidString }
        """
      Then no function gets an idempotence suggestion

    Scenario: The body adds something around its input, so a second time adds it again
      Given the Swift file:
        """swift
        func format(_ text: String) -> String { "<" + text + ">" }
        """
      Then no function gets an idempotence suggestion

    Scenario: The body has an effect that a test of the law would repeat
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String {
          print(text)
          return text
        }
        """
      Then no function gets an idempotence suggestion

    Scenario: The name is a mathematical function's
      `log10(log10(x))` isn't `log10(x)`, whatever the signature.

      Given the Swift file:
        """swift
        func log10(_ x: Double) -> Double { x }
        func sqrt(_ x: Double) -> Double { x }
        """
      Then no function gets an idempotence suggestion

  Rule: A guard or an early return costs nothing

    # Many functions that work for every value start with one.
    Scenario: A guard doesn't lower the score
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String {
          guard !text.isEmpty else { return "none" }
          return text.lowercased()
        }
        """
      Then these functions get an idempotence suggestion:
        | function      | score | tier   |
        | normalize(_:) | 70    | Likely |

  Rule: Results that can't be compared rule the law out, as `f(f(x)) == f(x)` can't be written for them

    Scenario: A function gets none if nothing makes its type Equatable
      Given the Swift file:
        """swift
        struct Handlers {
          var all: [() -> Void]
          func sorted() -> Handlers { self }
          mutating func trim() { all.removeLast() }
        }
        struct Path: Equatable { var parts: [String] }
        enum Side { case left, right }

        func normalize(_ handlers: Handlers) -> Handlers { handlers }
        func sanitize(_ lists: [Handlers]) -> [Handlers] { lists }
        func flatten(_ path: Path) -> Path { path }
        func canonicalize(_ side: Side) -> Side { .left }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions        |
        | idempotence        | canonicalize(_:) |
        | idempotence        | flatten(_:)      |
        | role-postcondition | sorted()         |

    Scenario Outline: A type is Equatable if <where> says so
      Given the Swift file:
        """swift
        struct Path { var parts: [String] }
        func normalize(_ path: Path) -> Path { path }
        """
      And the file "<file>":
        """swift
        <code>
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier   |
        | idempotence | normalize(_:) | 70    | Likely |

      Examples:
        | where           | file                         | code                                                                  |
        | another file    | Sources/Demo/More.swift      | extension Path: Hashable {}                                           |
        | a function `==` | Sources/Demo/More.swift      | func == (a: Path, b: Path) -> Bool { a.parts.count == b.parts.count } |
        | a test file     | Tests/DemoTests/Paths.swift  | @testable import Demo; extension Path: Equatable {}                   |

    Scenario: A type that can't be seen in full is let through
      Given the Swift file:
        """swift
        import SwiftUI

        struct Badge: View { var body: some View { Text("New") } }

        func normalize(_ font: Font) -> Font { font }
        func sanitize(_ badge: Badge) -> Badge { badge }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier   |
        | idempotence | sanitize(_:)  | 70    | Likely |
        | idempotence | normalize(_:) | 70    | Likely |
