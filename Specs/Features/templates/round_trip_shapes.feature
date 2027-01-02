Feature: How the two functions of a round trip can be written
  `decode(encode(x)) == x` can be about two functions, a method and a function, or an initializer and a property, and
  reading a value back can fail. This shows which of these `swift-infer discover` sees as a pair, and which pairs it
  drops. The names that make a pair are in round_trip.feature.

  Rule: A value can write itself, and its type can read it back

    Scenario: A method on the value pairs with a function that makes one
      Given the Swift file:
        """swift
        struct Flags: Equatable {
          var all: [Bool]
          func pack() -> UInt8 { all.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          static func unpack(_ byte: UInt8) -> Flags {
            Flags(all: (0..<8).reversed().map { byte >> $0 & 1 == 1 })
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions          | score | tier   |
        | round-trip | pack(), unpack(_:) | 75    | Strong |

    Scenario: An initializer pairs with the property its label names
      Given the Swift file:
        """swift
        struct Shade: Equatable {
          var red: Int
          init(hex: String) { red = Int(hex, radix: 16) ?? 0 }
          var hexString: String { String(red, radix: 16) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | score | tier   |
        | round-trip | 75    | Strong |

    # Today it is called `hex(hex:)`, a function there isn't, at line 1, where the type starts. The property is shown as
    # a function too, `hexString()`.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859
    @wip
    Scenario: The initializer of a pair is shown by its name and its line
      Given the Swift file:
        """swift
        struct Shade: Equatable {
          var red: Int
          init(hex: String) { red = Int(hex, radix: 16) ?? 0 }
          var hexString: String { String(red, radix: 16) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it says "init(hex:) (String) -> Shade — Sources/Demo/Demo.swift:3"

    # Only the initializers in a struct's own braces are read, and no page says so. An enum and a class are left out, and
    # so is a struct's initializer in an extension, which is where Swift programmers put one to keep the memberwise one.
    # Should they be read too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859
    @undecided
    Scenario: An enum's initializer isn't paired with its property
      Given the Swift file:
        """swift
        enum Suit: Equatable {
          case hearts, spades
          init(letter: String) { self = letter == "H" ? .hearts : .spades }
          var letter: String { self == .hearts ? "H" : "S" }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

    # The struct above, with its initializer moved.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859
    @undecided
    Scenario: An initializer in an extension isn't paired with its property
      Given the Swift file:
        """swift
        struct Shade: Equatable { var red: Int }

        extension Shade {
          init(hex: String) { red = Int(hex, radix: 16) ?? 0 }
          var hexString: String { String(red, radix: 16) }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

  Rule: A decode that can fail is paired if it throws

    Scenario: A decode that throws keeps the suggestion, with a warning about values that can't be read
      Given the Swift file:
        """swift
        struct BadByte: Error {}

        enum Flags {
          static func pack(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          static func unpack(_ byte: UInt8) throws -> [Bool] {
            guard byte < 128 else { throw BadByte() }
            return (0..<8).reversed().map { byte >> $0 & 1 == 1 }
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions            | score | tier   |
        | round-trip | pack(_:), unpack(_:) | 75    | Strong |
      And the doubts about the round-trip of "pack(_:), unpack(_:)" include "Throws on either side narrows"

    # Returning nil for bad input is as usual in Swift as throwing. The hidden value-round-trip is about `decode` alone,
    # and asks the reader to write the other half "because only you know it", though `encode` is on the line above.
    # Should `(Seat) -> String` and `(String) -> Seat?` be a pair?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/858
    @undecided
    Scenario: A decode that returns an optional isn't paired with its encode
      Given the Swift file:
        """swift
        struct Seat: Equatable { var row: Int }

        enum SeatText {
          static func encode(_ seat: Seat) -> String { "row \(seat.row)" }
          static func decode(_ text: String) -> Seat? { Int(text.dropFirst(4)).map { Seat(row: $0) } }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule             | functions  | score | tier     |
        | value-round-trip | decode(_:) | 35    | Possible |
        | input-totality   | decode(_:) | 30    | Possible |
      And the doubts about the value-round-trip of "decode(_:)" include "You must supply `write`"

  Rule: An async function is never paired

    # The same two functions without `async` are a Strong round trip. With it neither is suggested, whether or not it
    # can throw. The reference lists `async` among the things that rule a function out, but the output doesn't say that
    # it did. Should they be suggested, or should the output say why not?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/845
    @undecided
    Scenario Outline: An <effects> pair gets no suggestion
      Given the Swift file:
        """swift
        enum Flags {
          static func pack(_ flags: [Bool]) <effects> -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          static func unpack(_ byte: UInt8) <effects> -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

      Examples:
        | effects      |
        | async        |
        | async throws |

  Rule: A pair whose result changes from one call to the next can't be a round trip

    Scenario: An encrypt that adds something random gets none
      Given the Swift file:
        """swift
        enum Flags {
          static func pack(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          static func unpack(_ byte: UInt8) -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }

        enum Safe {
          static func encrypt(_ code: Int) -> [Int] {
            let salt = Int.random(in: 1...9)
            return [salt, code * salt]
          }
          static func decrypt(_ parts: [Int]) -> Int { parts[1] / parts[0] }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions            | score | tier   |
        | round-trip | pack(_:), unpack(_:) | 75    | Strong |

    # `Date()` reads the clock, and rules a pair out. `Date(timeIntervalSince1970:)` doesn't: it gives the same date for
    # the same number. It rules the pair out as well, and so do `Date.distantPast` and `UUID(uuidString:)`. Should these
    # be let through?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/844
    @undecided
    Scenario: Making a date from a number is taken for reading the clock, so the pair isn't suggested
      Given the Swift file:
        """swift
        import Foundation

        enum Stamp {
          static func pack(_ date: Date) -> Double { date.timeIntervalSince1970 }
          static func unpack(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

  Rule: A project's own text format is a round trip, whatever else its type can do

    # Seat is the type of round_trip.feature, where the same two functions are a Strong round trip. Adding `Codable`
    # leaves only the other two suggestions. The tool takes it that testing the type's JSON covers this format too.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/857
    @wip
    Scenario: A Codable type keeps the round trip of its own text format
      Given the Swift file:
        """swift
        struct Seat: Equatable, Codable {
          var row: Int
          var place: Int
        }

        enum SeatText {
          static func encode(_ seat: Seat) -> String { "\(seat.row)-\(seat.place)" }
          static func decode(_ text: String) -> Seat {
            let parts = text.split(separator: "-").compactMap { Int($0) }
            return Seat(row: parts.first ?? 0, place: parts.last ?? 0)
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions              | score | tier     |
        | round-trip     | encode(_:), decode(_:) | 75    | Strong   |
        | normal-form    | encode(_:), decode(_:) | 40    | Likely   |
        | input-totality | decode(_:)             | 30    | Possible |

    # An Int is Codable, so its text formats are dropped in the same way. Only the other two suggestions are there.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/857
    @wip
    Scenario: A number written as text and read back is a round trip
      Given the Swift file:
        """swift
        enum Base36 {
          static func encode(_ number: Int) -> String { String(number, radix: 36) }
          static func decode(_ text: String) -> Int { Int(text, radix: 36) ?? 0 }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions              | score | tier     |
        | round-trip     | encode(_:), decode(_:) | 75    | Strong   |
        | normal-form    | encode(_:), decode(_:) | 40    | Likely   |
        | input-totality | decode(_:)             | 30    | Possible |

    Scenario: A Codable type packed into bytes keeps its round trip
      Given the Swift file:
        """swift
        struct Seat: Equatable, Codable { var row: UInt8 }

        enum SeatBytes {
          static func pack(_ seat: Seat) -> [UInt8] { [seat.row] }
          static func unpack(_ bytes: [UInt8]) -> Seat { Seat(row: bytes.first ?? 0) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions            | score | tier     |
        | round-trip     | pack(_:), unpack(_:) | 75    | Strong   |
        | normal-form    | pack(_:), unpack(_:) | 40    | Likely   |
        | input-totality | unpack(_:)           | 35    | Possible |
