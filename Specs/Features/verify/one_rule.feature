Feature: Finding out whether the code keeps one suggested rule
  A suggestion is a guess, read from the code. `swift-infer verify --suggestion` puts it to the test: it builds a small
  program that calls your functions with thousands of made-up values, and says whether the rule held for all of them.
  `swift-infer discover` prints the identity it asks for (docs/user/reference.md, `verify`).

  # A scenario tagged @builds has a program built and run, which takes some 20 seconds. verify/later.feature shows how
  # to check again after a change, and how a failure can stop a build server.

  Rule: A rule that the code breaks is reported with an input that breaks it

    # `encode` drops the minus sign, so -1 comes back as 1. The first input that fails is a long number, which is then
    # made smaller for as long as it still fails.
    @builds
    Scenario: A number that loses its sign is caught, and the input is cut down to -1 and written as a test
      Given the Swift file:
        """swift
        public enum ZigZag {
          public static func encode(_ value: Int) -> UInt { value.magnitude }
          public static func decode(_ raw: UInt) -> Int { Int(truncatingIfNeeded: raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0xAC62B43C7E943E95"
      Then it says "✗ verify fails: round-trip ZigZag.encode/ZigZag.decode over Int, counterexample at trial"
      And it says "minimal counterexample: -1"
      And the file "Tests/Generated/SwiftInfer/round-trip/ZigZag.encode_regression_1BAD6B8C.swift" has:
        """swift
        @Test func encode_decode_roundTrip_regression_1BAD6B8C() {
            let value: Int = -1
            #expect(ZigZag.decode(ZigZag.encode(value)) == value)
        }
        """

  Rule: A rule that held for every value is said to hold, with how many were tried

    @builds
    Scenario: A correct encoder and decoder hold for 1000 random values and 1000 near the limits
      Given the Swift file:
        """swift
        public enum ZigZag {
          public static func encode(_ value: Int) -> UInt {
            UInt(bitPattern: (value << 1) ^ (value >> (Int.bitWidth - 1)))
          }

          public static func decode(_ raw: UInt) -> Int {
            Int(bitPattern: raw >> 1) ^ -Int(bitPattern: raw & 1)
          }
        }
        """
      When I run "swift-infer verify --suggestion 0xAC62B43C7E943E95"
      Then it says:
        """
        ✓ verify holds (strong): round-trip ZigZag.encode/ZigZag.decode over Int,
            1000 default trials + 1000 edge-case-biased trials, all pass
        """

    # The rule is false: two backslashes in a row become one, and doing it again leaves none. But the made-up text never has a
    # backslash in it, nor a quote, `<`, `&` or `%`, so no number of tries could show that. The answer doesn't say so.
    # Should values be made from the characters a function compares with, or the answer say which were never tried?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/876
    @builds @undecided
    Scenario: A false rule about backslashes is said to hold, as no text with a backslash is tried
      Given the Swift file:
        """swift
        public enum Text {
          /// Takes out the backslash before an escaped character.
          public static func unescape(_ input: String) -> String {
            var output = ""
            var escaped = false
            for character in input {
              if character == "\\", !escaped {
                escaped = true
              } else {
                output.append(character)
                escaped = false
              }
            }
            return output
          }
        }
        """
      When I run "swift-infer verify --suggestion 0xDF79E1C8080B184F"
      Then it says:
        """
        ✓ verify holds (strong): idempotence on Text.unescape over String,
            1000 default trials + 1000 edge-case-biased trials, all pass
        """

  Rule: What runs is what the suggestion names

    # The suggestion pairs version 1's encoder with version 2's decoder, which don't belong together. Version 1 has a
    # decoder of its own, which would pass.
    @builds
    Scenario: The encoder of one version doesn't fit the decoder of another
      Given the Swift file:
        """swift
        public enum CodecV1 {
          public static func encode(_ value: Int) -> UInt { UInt(bitPattern: value) }
          public static func decode(_ raw: UInt) -> Int { Int(bitPattern: raw) }
        }

        public enum CodecV2 {
          public static func encode(_ value: Int) -> UInt { ~UInt(bitPattern: value) }
          public static func decode(_ raw: UInt) -> Int { Int(bitPattern: ~raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0x5E8CD81363F1E23A"
      Then it says "✗ verify fails: round-trip CodecV1.encode/CodecV2.decode over Int"

    # The suggestion names `decode(legacy:)`, which turns every bit over. The `decode` beside it would pass.
    @builds
    Scenario: A decoder isn't confused with another that differs only in its argument's label
      Given the Swift file:
        """swift
        public enum WireEncoder {
          public static func encode(_ value: Int) -> UInt { UInt(bitPattern: value) }
        }

        public enum WireDecoder {
          public static func decode(_ raw: UInt) -> Int { Int(bitPattern: raw) }
          public static func decode(legacy raw: UInt) -> Int { Int(bitPattern: ~raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0x96B4AA17234ABFCD"
      Then it says "✗ verify fails: round-trip WireEncoder.encode/WireDecoder.decode(legacy:) over Int"

    @builds
    Scenario: A writer and a reader that do belong together pass
      Given the Swift file:
        """swift
        public struct FlagWriter {
          public static func serialize(_ flags: [Bool]) -> String { flags.map { $0 ? "1" : "0" }.joined() }
        }

        public struct FlagReader {
          public static func deserialize(_ text: String) -> [Bool] { text.map { $0 == "1" } }
        }
        """
      When I run "swift-infer verify --suggestion 0x31A6C4AC0C45255B"
      Then it says "✓ verify holds (strong): round-trip FlagWriter.serialize/FlagReader.deserialize over [Bool]"

    # `Price` is the Money target's, and both functions are in the Demo target.
    @builds
    Scenario: A pair that one target adds to another target's type passes
      Given the file "Package.swift":
        """swift
        // swift-tools-version: 6.0
        import PackageDescription

        let package = Package(
          name: "Demo",
          platforms: [.macOS(.v14)],
          products: [.library(name: "Demo", targets: ["Demo", "Money"])],
          targets: [.target(name: "Demo", dependencies: ["Money"]), .target(name: "Money")]
        )
        """
      And the file "Sources/Money/Money.swift":
        """swift
        public struct Price: Equatable, Sendable {
          public var cents: Int

          public init(cents: Int) { self.cents = cents }
        }
        """
      And the Swift file:
        """swift
        import Money

        extension Price {
          public static func encode(_ price: Price) -> Int { price.cents }
          public static func decode(_ raw: Int) -> Price { Price(cents: raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0xA422B62A392488F6"
      Then it says "✓ verify holds (strong): round-trip Price.encode/Price.decode over Price"

    # Making a value from another and taking it out again is a round trip too. Today the program calls the initializer
    # as if it were a method, and the property as if it were a function, so it doesn't compile.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/877
    @builds @wip
    Scenario: A round trip through an initializer and a property can be checked
      Given the Swift file:
        """swift
        public struct Pair: Equatable, Sendable {
          public var first: Int
          public var second: Int

          public init(first: Int, second: Int) {
            self.first = first
            self.second = second
          }
        }

        public struct Coordinates: Equatable, Sendable {
          public var x: Int
          public var y: Int

          public init(x: Int, y: Int) {
            self.x = x
            self.y = y
          }

          public init(pair: Pair) {
            x = pair.first
            y = pair.second
          }

          public var asPair: Pair { Pair(first: x, second: y) }
        }
        """
      When I run "swift-infer verify --suggestion 0x5D1E13F3814A5731"
      Then it says "✓ verify holds (strong): round-trip"

    # Reading the code can't always tell that a function writes a file, and verify calls it 2000 times or more. The user
    # docs don't warn of that. Should verify run where it can't write, or say what a function may do before it runs it?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/842
    @builds @undecided
    Scenario: A function that saves its text overwrites the file
      Given the file "notes.txt":
        """
        Buy milk
        """
      And the Swift file:
        """swift
        import Foundation

        public enum Notes {
          static let file = URL(fileURLWithPath: "../../notes.txt", relativeTo: URL(fileURLWithPath: #filePath))

          /// Saves the text, and gives it back in lower case.
          public static func format(_ text: String) -> String {
            try? text.write(to: file, atomically: true, encoding: .utf8)
            return text.lowercased()
          }
        }
        """
      When I run "swift-infer verify --suggestion 0xA877083A27847BEC"
      Then it says "✓ verify holds (strong): idempotence on Notes.format over String"
      And the file "notes.txt" doesn't have "Buy milk"

  Rule: A rule that can't be tested is an error that says why, never a pass

    # Only the class itself can make a Session, so there is nothing to try the rule on.
    Scenario: A type that no value can be made of
      Given the Swift file:
        """swift
        public final class Session: Equatable {
          public let user: String

          private init(user: String) { self.user = user }

          public static func == (one: Session, other: Session) -> Bool { one.user == other.user }
        }

        public func normalize(_ session: Session) -> Session { session }
        """
      When I run "swift-infer verify --suggestion 0x40B7FA7D54FEF637"
      Then it exits with 1
      And it says "no generator could be derived for carrier type 'Session'"

    # This rule says that a title without "the " comes back as it was. An accepted one still becomes a test.
    Scenario: A kind of rule that verify can't run
      Given the Swift file:
        """swift
        /// Drops the "the " that a title starts with, for sorting.
        public func normalize(_ title: String) -> String {
          title.hasPrefix("the ") ? String(title.dropFirst(4)) : title
        }
        """
      When I run "swift-infer verify --suggestion 0xFB1725D2CE94EDB9"
      Then it exits with 1
      And it says "template 'guard-domain' has no verify composer, so its law is proposed but never executed"

    # `encode` gives back the wrong type.
    @builds
    Scenario: Code that doesn't compile is an error with the compiler's own message
      Given the Swift file:
        """swift
        public enum ZigZag {
          public static func encode(_ value: Int) -> UInt { value }
          public static func decode(_ raw: UInt) -> Int { Int(truncatingIfNeeded: raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0xAC62B43C7E943E95"
      Then it exits with 1
      And it says "cannot convert return expression of type 'Int' to return type 'UInt'"

    # The tutorial's own Package.swift has no `products:` either, and neither do most apps and commands. Today the build
    # fails, since "product 'Demo' required by package 'ac62'" isn't found, and no page of the docs asks for one.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/879
    @builds @wip
    Scenario: A package that offers no library can be checked
      Given the file "Package.swift":
        """swift
        // swift-tools-version: 6.1
        import PackageDescription

        let package = Package(
            name: "Demo",
            platforms: [.macOS(.v14)],
            targets: [
                .target(name: "Demo"),
                .testTarget(name: "DemoTests", dependencies: ["Demo"]),
            ]
        )
        """
      And the Swift file:
        """swift
        public enum ZigZag {
          public static func encode(_ value: Int) -> UInt { value.magnitude }
          public static func decode(_ raw: UInt) -> Int { Int(truncatingIfNeeded: raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0xAC62B43C7E943E95"
      Then it says "minimal counterexample: -1"

  Rule: The start of an identity is enough, if only one suggestion has it

    # No Session can be made to try the rule on, so the run ends there. It has found the suggestion by then.
    Scenario: The start of an identity picks the one suggestion that has it
      Given the Swift file:
        """swift
        public final class Session: Equatable {
          public let user: String

          private init(user: String) { self.user = user }

          public static func == (one: Session, other: Session) -> Bool { one.user == other.user }
        }

        public func normalize(_ session: Session) -> Session { session }
        public func trim(_ title: String) -> String { String(title.drop { $0 == " " }) }
        """
      When I run "swift-infer verify --suggestion 40B7"
      Then it exits with 1
      And it says "no generator could be derived for carrier type 'Session'"

    Scenario: Two suggestions that start the same are both named
      Given the Swift file:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
          public static func trim(_ title: String) -> String { String(title.drop { $0 == " " }) }
        }
        """
      When I run "swift-infer verify --suggestion 9"
      Then it exits with 1
      And it says "0x950887AD6500CC5E"
      And it says "0x9EE9020F34B5BF22"

    Scenario: An identity that no suggestion has is an error, which names the nearest
      Given the Swift file:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
        }
        """
      When I run "swift-infer verify --suggestion 0x1234"
      Then it exits with 1
      And it says "no suggestion found with identity-hash prefix '0x1234'. Nearest known hashes: 0x950887AD6500CC5E"
