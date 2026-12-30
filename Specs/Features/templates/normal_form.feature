Feature: Reading a text and writing it out tidies it once and for all
  A program that parses a text and writes it out again may change it: spaces go, comments are lost. But if it does the
  same to its own output, nothing more should change. discover calls this rule normal-form, and suggests it for a
  function that parses text into a value and one that turns the value back into text. That the text itself comes back
  unchanged is a stronger rule, round-trip: see round_trip.feature.

  Rule: A function that parses text and one that writes it back share the rule

    Scenario: parse and render of one type get it, below the round trip
      Given the Swift file:
        """swift
        public struct Note: Equatable { public var lines: [Substring] }
        public enum NoteFormat {
            public static func parse(_ text: String) throws -> Note { Note(lines: text.split(separator: "\n")) }
            public static func render(_ note: Note) -> String { note.lines.joined(separator: "\n") }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions             | score | tier     |
        | round-trip     | parse(_:), render(_:) | 75    | Strong   |
        | normal-form    | parse(_:), render(_:) | 40    | Likely   |
        | input-totality | parse(_:)             | 35    | Possible |
      And the doubts about the normal-form of "parse(_:), render(_:)" include "STATE THE STRONGER LAW INSTEAD"

    Scenario: The name has to say that the text is read
      The pair is still a round trip, as load and save are known to undo each other.

      Given the Swift file:
        """swift
        public struct Note: Equatable { public var lines: [Substring] }
        public enum NoteFormat {
            public static func load(_ text: String) -> Note { Note(lines: text.split(separator: "\n")) }
            public static func save(_ note: Note) -> String { note.lines.joined(separator: "\n") }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions          | score | tier   |
        | round-trip | load(_:), save(_:) | 75    | Strong |

    # The suggestion's own text says what to do if `parse` returns nil for a text it can't read. But such a `parse` is
    # never paired with the function that writes the text: only input-totality is suggested.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/858
    @wip
    Scenario: A parse that returns nil for a text it can't read keeps the rule
      Given the Swift file:
        """swift
        public struct Note: Equatable { public var lines: [Substring] }
        public enum NoteFormat {
            public static func parseNote(_ text: String) -> Note? { Note(lines: text.split(separator: "\n")) }
            public static func noteText(_ note: Note) -> String { note.lines.joined(separator: "\n") }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions                   | score | tier     |
        | normal-form    | parseNote(_:), noteText(_:) | 40    | Likely   |
        | input-totality | parseNote(_:)               | 30    | Possible |

  Rule: Being declared in the same type adds 5 points

    Scenario: A parser apart from the value's own text stays Possible, but is shown
      Given the Swift file:
        """swift
        public struct Note: Equatable {
            public var lines: [Substring]
            public func plainText() -> String { lines.joined(separator: "\n") }
        }
        public enum NoteParser {
            public static func parseNote(_ text: String) -> Note { Note(lines: text.split(separator: "\n")) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions                  | score | tier     |
        | normal-form    | plainText(), parseNote(_:) | 35    | Possible |
        | input-totality | parseNote(_:)              | 30    | Possible |

    # Two functions outside any type are in no type at all. They get the 5 points too, and the reason "Both halves are
    # declared on the same type", which makes the suggestion Likely.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/854
    @wip
    Scenario: Two functions outside any type don't get the points
      Given the Swift file:
        """swift
        public struct Note: Equatable { public var lines: [Substring] }
        public func parseNote(_ text: String) -> Note { Note(lines: text.split(separator: "\n")) }
        public func noteText(_ note: Note) -> String { note.lines.joined(separator: "\n") }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions                   | score | tier     |
        | normal-form    | parseNote(_:), noteText(_:) | 35    | Possible |
        | input-totality | parseNote(_:)               | 30    | Possible |

  Rule: The function that writes the text is known by its types alone

    # `summary` doesn't write the note: it says how long it is. Two lines give "2 lines", and reading that and writing
    # it gives "1 lines", so the rule is false. It is Likely, as any function from the value to text will do. Should
    # the name have to say that it writes the value?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/759
    @undecided
    Scenario: A function that only describes the value is taken for the one that writes it
      Given the Swift file:
        """swift
        public struct Note: Equatable { public var lines: [Substring] }
        public enum NoteFormat {
            public static func parse(_ text: String) -> Note { Note(lines: text.split(separator: "\n")) }
            public static func summary(_ note: Note) -> String { "\(note.lines.count) lines" }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions              | score | tier     |
        | normal-form    | parse(_:), summary(_:) | 40    | Likely   |
        | input-totality | parse(_:)              | 30    | Possible |
