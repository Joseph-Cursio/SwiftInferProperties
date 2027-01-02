Feature: Functions that must never crash
  Some functions have to cope with anything they are given: one that reads text or bytes from outside, and one that
  answers yes or no. They may refuse an input, by throwing, or by returning nil or false. They may not crash on it.
  The rule is called input-totality for the first kind, and predicate for the second.

  Rule: A function that reads text or bytes must cope with whatever they hold

    Scenario: Functions named parse or decode that take text get the rule
      Being able to throw adds 5 points, and an argument label that names the content adds 10.

      Given the Swift file:
        """swift
        public struct Header { public var name: String }
        public func parseHeader(_ line: String) -> Header? { Header(name: line) }
        public func decodeHeader(_ line: String) throws -> Header { Header(name: line) }
        public func parseHeader(text: String) -> Header? { Header(name: text) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions          | score | tier     |
        | input-totality | parseHeader(text:) | 40    | Likely   |
        | input-totality | decodeHeader(_:)   | 35    | Possible |
        | input-totality | parseHeader(_:)    | 30    | Possible |

    Scenario: Taking text isn't enough, if the name doesn't say that it is read
      Given the Swift file:
        """swift
        public func countWords(_ text: String) -> Int { text.split(separator: " ").count }
        public func parseWords(_ text: String) -> [Substring] { text.split(separator: " ") }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions      |
        | input-totality | parseWords(_:) |

    Scenario: Taking bytes is enough, whatever the name, unless it says that they are sent
      Given the Swift file:
        """swift
        public func checksum(_ bytes: [UInt8]) -> UInt8 { bytes.reduce(0, &+) }
        public func sendFrame(_ bytes: [UInt8]) -> Int { bytes.count }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions    | score | tier     |
        | input-totality | checksum(_:) | 35    | Possible |

    Scenario: Text that says where to look isn't the text to read
      Given the Swift file:
        """swift
        public struct Settings { public var lines: [Substring] }
        public func parseSettings(file: String) -> Settings { Settings(lines: []) }
        public func parseSettings(path: String) -> Settings { Settings(lines: []) }
        public func parseSettings(_ text: String) -> Settings { Settings(lines: text.split(separator: "\n")) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions         |
        | input-totality | parseSettings(_:) |

    # `contentsOfFile` is the label Foundation itself uses for a file's path, but it isn't among the labels that are
    # read as a place, such as `file` and `path`. So the test would try random text as the names of files, unless the
    # function itself is seen to read one: with `String(contentsOfFile: path)` in it, it is left out. Should the label
    # be?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/856
    @undecided
    Scenario: A path labelled contentsOfFile is taken for the text to read
      Given the Swift file:
        """swift
        public func parseLines(contentsOfFile path: String) throws -> [Substring] {
            try Disk.text(at: path).split(separator: "\n")
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions                   | score | tier     |
        | input-totality | parseLines(contentsOfFile:) | 35    | Possible |

    # Only functions are looked at. A failable initializer is a usual way to read text in Swift, and it can crash in
    # the same ways. Should it get the rule too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859
    @undecided
    Scenario: An initializer that reads text gets no suggestion, though a function that does the same gets one
      Given the Swift file:
        """swift
        public struct Age {
            public var years: Int
            public init?(parsing text: String) { years = Int(text)! }
            public static func parse(_ text: String) -> Age? { Age(parsing: text) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions |
        | input-totality | parse(_:) |

    Scenario: Code that can be seen to crash is a reason for the rule
      Given the Swift file:
        """swift
        public func parseAge(_ text: String) -> Int { Int(text)! }
        """
      When I run "swift-infer discover --target Demo"
      Then the reasons for the input-totality of "parseAge(_:)" are:
        """
        `parseAge` leads with the interpretation verb `parse` and takes a `String` — it reads the argument as a structure, so it owes TOTALITY over every string that type admits (+30)
        `parseAge` can trap (a force unwrap (`!`)) — the case this law exists to catch, so it is stated rather than withheld as impure
        """

    Scenario: The suggestion says that throwing and returning nil are fine
      Given the Swift file:
        """swift
        public func parseAge(_ text: String) -> Int? { Int(text) }
        """
      When I run "swift-infer discover --target Demo"
      Then the doubts about the input-totality of "parseAge(_:)" include "THROWING IS NOT A VIOLATION"
      And the doubts about the input-totality of "parseAge(_:)" include "Returning `nil` is the same."

  Rule: A function that answers yes or no must have an answer for every value

    Scenario: A function that takes something and returns a Bool gets the rule
      Without an argument there is nothing to try. One that can throw or wait has more than two answers.

      Given the Swift file:
        """swift
        public func isWeekend(_ day: Int) -> Bool { day == 6 || day == 7 }
        public func mayEnter(_ name: String, age: Int) -> Bool { !name.isEmpty && age >= 18 }
        public func isOpen() -> Bool { true }
        public func isAllowed(_ name: String) throws -> Bool { !name.isEmpty }
        public func isTaken(_ name: String) async -> Bool { name.isEmpty }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions        | score | tier     |
        | predicate | isWeekend(_:)    | 20    | Possible |
        | predicate | mayEnter(_:age:) | 20    | Possible |

    Scenario: An answer that depends on the disk or the clock can't be tested with random values
      Given the Swift file:
        """swift
        import Foundation

        public func isSaved(_ name: String) -> Bool { FileManager.default.fileExists(atPath: name) }
        public func isExpired(_ date: Date) -> Bool { date < Date() }
        public func isShort(_ name: String) -> Bool { name.count < 5 }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions   |
        | predicate | isShort(_:) |

    # The rule is that the function never crashes, and `startsWithCapital` crashes on "". Code that can be seen to
    # crash keeps a function from every rule but input-totality, where it counts as a reason. `discover --help` says
    # that a rule like predicate is always shown. Should predicate treat it as input-totality does?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/855
    @undecided
    Scenario: A yes or no function that can be seen to crash gets no suggestion
      Given the Swift file:
        """swift
        public func startsWithCapital(_ word: String) -> Bool { word.first!.isUppercase }
        public func endsWithDot(_ word: String) -> Bool { word.last == "." }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions       |
        | predicate | endsWithDot(_:) |

    # A yes or no function of two values of one type, both without a label, is taken for an ordering, whatever its
    # name. As `overlaps` doesn't name an ordering, that suggestion scores 15 and is dropped, and nothing takes its
    # place. With a label on the second argument it is a predicate. `discover --help` says predicate is shown at any
    # score.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/855
    @wip
    Scenario: A yes or no function of two values must have an answer for every pair
      Given the Swift file:
        """swift
        public struct Slot { public var start: Int; public var end: Int }
        public func overlaps(_ first: Slot, _ second: Slot) -> Bool {
            first.start < second.end && second.start < first.end
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions      | score | tier     |
        | predicate | overlaps(_:_:) | 20    | Possible |

  Rule: These rules are shown even at a low score, because the function has to keep them

    Scenario: --no-include-possible doesn't hide them
      It hides `tidy`, whose rule, that doing it twice is the same as once, is only a guess.

      Given the Swift file:
        """swift
        public func parseWords(_ text: String) -> [Substring] { text.split(separator: " ") }
        public func isShort(_ name: String) -> Bool { name.count < 5 }
        public func tidy(_ name: String) -> String { name.lowercased() }
        """
      When I run "swift-infer discover --target Demo --no-include-possible"
      Then it suggests:
        | rule           | functions      | score | tier     |
        | input-totality | parseWords(_:) | 30    | Possible |
        | predicate      | isShort(_:)    | 20    | Possible |

    Scenario: For a private function it is advice only, as no test can call it
      Given the Swift file:
        """swift
        private func isHidden(_ name: String) -> Bool { name.hasPrefix(".") }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule      | functions    | score | tier     |
        | predicate | isHidden(_:) | 20    | Advisory |
      And the doubts about the predicate of "isHidden(_:)" include "no test can call it"
