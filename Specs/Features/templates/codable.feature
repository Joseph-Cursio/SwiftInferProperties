Feature: Saving a value and loading it gives back the same value
  A Codable type can be written as JSON and read back. If its author wrote that code by hand, it can lose something on
  the way. discover then suggests the rule codable-round-trip: decoding what was encoded gives an equal value.

  Rule: A type that encodes and decodes itself by hand gets the rule

    Scenario: A hand-written init(from:) and encode(to:) are a Likely suggestion
      This one loses the currency. discover doesn't see that: it asks for a test, and the test would.

      Given the Swift file:
        """swift
        public struct Money: Codable, Equatable {
            public var cents: Int
            public var currency: String

            enum CodingKeys: String, CodingKey { case cents }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                cents = try container.decode(Int.self, forKey: .cents)
                currency = "EUR"
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(cents, forKey: .cents)
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions   | score | tier   |
        | codable-round-trip | encode(to:) | 50    | Likely |
      And the reasons for the codable-round-trip of "encode(to:)" are:
        """
        `Money` declares a custom `Codable` conformance (hand-written `encode(to:)` + `init(from:)`) — an intended round-trip: `decode(encode(x)) == x` (+50)
        """

    Scenario: The two halves can be in different places
      Given the Swift file:
        """swift
        public final class Counter: Encodable {
            public let count: Int
            public init(count: Int) { self.count = count }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(count)
            }
        }

        extension Counter: Decodable {
            public convenience init(from decoder: any Decoder) throws {
                self.init(count: try decoder.singleValueContainer().decode(Int.self))
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions   | score | tier   |
        | codable-round-trip | encode(to:) | 50    | Likely |

    # An initializer in the body of an enum isn't read, so the enum seems to have only one half. In an extension of
    # the same enum it is read, as the next scenario shows.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859
    @wip
    Scenario: An enum that encodes and decodes itself by hand gets the rule
      Given the Swift file:
        """swift
        public enum Shape: Codable, Equatable {
            case dot, line

            public init(from decoder: any Decoder) throws {
                let name = try decoder.singleValueContainer().decode(String.self)
                self = name == "dot" ? .dot : .line
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(self == .dot ? "dot" : "line")
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions   | score | tier   |
        | codable-round-trip | encode(to:) | 50    | Likely |

    Scenario: An enum that does it in an extension gets the rule
      Given the Swift file:
        """swift
        public enum Shape: Equatable { case dot, line }

        extension Shape: Codable {
            public init(from decoder: any Decoder) throws {
                let name = try decoder.singleValueContainer().decode(String.self)
                self = name == "dot" ? .dot : .line
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(self == .dot ? "dot" : "line")
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule               | functions   | score | tier   |
        | codable-round-trip | encode(to:) | 50    | Likely |

  Rule: Code that the compiler writes needs no test of its own

    Scenario: A type that only says it is Codable gets no suggestion
      Given the Swift file:
        """swift
        public struct Money: Codable, Equatable {
            public var cents: Int
            public var currency: String
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

    # With one half written by hand, the other is still the compiler's, and the two can disagree. Here a price is
    # saved in cents and read as whole euros. Should one hand-written half be enough for the rule?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859
    @undecided
    Scenario: A type with only one half written by hand gets no suggestion
      Given the Swift file:
        """swift
        public struct Price: Codable, Equatable {
            public var cents: Int

            enum CodingKeys: String, CodingKey { case cents }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                cents = try container.decode(Int.self, forKey: .cents) * 100
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

    # The compiler writes both halves, but the list of keys is written by hand, and leaves the currency out. So a
    # value in dollars comes back in euros. Should a list of keys that leaves out a property be enough for the rule?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/859
    @undecided
    Scenario: A type whose list of keys leaves out a property gets no suggestion
      Given the Swift file:
        """swift
        public struct Money: Codable, Equatable {
            public var cents: Int
            public var currency = "EUR"

            enum CodingKeys: String, CodingKey { case cents }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

  Rule: The suggestion says when the rule may not be meant, or can't be checked

    Scenario Outline: Every such suggestion warns about <what>
      The words are the same for each type, whether or not they fit it.

      Given the Swift file:
        """swift
        public struct Counter: Codable {
            public var count: Int

            public init(from decoder: any Decoder) throws {
                count = try decoder.singleValueContainer().decode(Int.self)
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(count)
            }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then the doubts about the codable-round-trip of "encode(to:)" include "<words>"

      Examples:
        | what                                        | words                                      |
        | a type that leaves something out on purpose | may be deliberately LOSSY                  |
        | a type that reads an older layout           | MIGRATION-shaped                           |
        | a type whose values can't be compared       | needs the type to be `Equatable`           |
        | NaN and infinity, which JSON can't hold     | NaN or Infinity are not JSON-representable |
