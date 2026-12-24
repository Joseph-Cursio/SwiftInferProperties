Feature: Which test assertions TestLifter reads as a round trip
  A test that encodes a value, decodes it and compares the two already states a law for one value:
  `decode(encode(x)) == x`. TestLifter reads it, so `swift-infer discover` can suggest the law for every value
  (docs/SwiftInferProperties PRD v1.0.md, §7.3). In `g(f(x)) == x`, `f` is the forward function and `g` the backward one.

  Rule: The whole round trip can be in the assertion

    Scenario: Either side can come first, in XCTest or Swift Testing
      Given the test file:
        """swift
        final class CoderTests: XCTestCase {
          func testRoundTrip() { XCTAssertEqual(decode(encode(value)), value) }
          func testValueFirst() { XCTAssertEqual(value, decode(encode(value))) }
        }

        @Test func roundTrip() { #expect(decode(encode(value)) == value) }
        @Test func valueFirst() { #expect(value == decode(encode(value))) }
        """
      Then TestLifter reads these round trips:
        | test           | forward | backward |
        | testRoundTrip  | encode  | decode   |
        | testValueFirst | encode  | decode   |
        | roundTrip      | encode  | decode   |
        | valueFirst     | encode  | decode   |

    Scenario: A `try` makes no difference
      Coders usually throw, so this is how most of these tests are written. `try?` and `try!` are read the same way.

      Given the test file:
        """swift
        final class CoderTests: XCTestCase {
          func testRoundTrip() throws { XCTAssertEqual(try decode(encode(value)), value) }

          func testBothThrow() throws {
            let encoded = try encode(value)
            let recovered = try decode(encoded)
            XCTAssertEqual(recovered, value)
          }
        }

        @Test func roundTrip() throws { #expect(try decode(encode(value)) == value) }
        """
      Then TestLifter reads these round trips:
        | test          | forward | backward |
        | testRoundTrip | encode  | decode   |
        | testBothThrow | encode  | decode   |
        | roundTrip     | encode  | decode   |

    Scenario: The functions can be methods, named without what they are called on
      The value goes in as an argument, or as what a method with no arguments is called on.

      Given the test file:
        """swift
        @Test func coder() { #expect(coder.decode(coder.encode(value)) == value) }
        @Test func chain() { #expect(Config.parse(text).serialized() == text) }
        """
      Then TestLifter reads these round trips:
        | test  | forward | backward   |
        | coder | encode  | decode     |
        | chain | parse   | serialized |

    Scenario: The value can be a constant or a literal
      Given the test file:
        """swift
        @Test func constant() { #expect(decode(encode(Self.sample)) == Self.sample) }
        @Test func literal() { #expect(decode(encode("a b")) == "a b") }
        """
      Then TestLifter reads these round trips:
        | test     | forward | backward |
        | constant | encode  | decode   |
        | literal  | encode  | decode   |

    Scenario: A function that undoes itself is both
      Given the test file:
        """swift
        @Test func twice() { #expect(reverse(reverse(value)) == value) }
        """
      Then TestLifter reads these round trips:
        | test  | forward | backward |
        | twice | reverse | reverse  |

  Rule: Or it can be split over several lines

    Scenario: Two bindings, then XCTAssertEqual or `#expect`
      Given the test file:
        """swift
        final class CoderTests: XCTestCase {
          func testRoundTrip() {
            let encoded = encode(original)
            let recovered = decode(encoded)
            XCTAssertEqual(recovered, original)
          }

          func testOriginalFirst() {
            let encoded = encode(original)
            let recovered = decode(encoded)
            XCTAssertEqual(original, recovered)
          }
        }

        @Test func roundTrip() {
          let encoded = encode(original)
          let recovered = decode(encoded)
          #expect(recovered == original)
        }
        """
      Then TestLifter reads these round trips:
        | test              | forward | backward |
        | testRoundTrip     | encode  | decode   |
        | testOriginalFirst | encode  | decode   |
        | roundTrip         | encode  | decode   |

    Scenario: One `let` can hold any part of it
      Given the test file:
        """swift
        @Test func forwardOnly() {
          let encoded = encode(original)
          #expect(decode(encoded) == original)
        }

        @Test func both() {
          let recovered = decode(encode(original))
          #expect(recovered == original)
        }

        final class CoderTests: XCTestCase {
          func testBoth() {
            let recovered = decode(encode(original))
            XCTAssertEqual(recovered, original)
          }
        }
        """
      Then TestLifter reads these round trips:
        | test        | forward | backward |
        | forwardOnly | encode  | decode   |
        | both        | encode  | decode   |
        | testBoth    | encode  | decode   |

  Rule: Anything else is not a round trip

    Scenario: The value that comes back is compared with another
      Given the test file:
        """swift
        @Test func other() { #expect(decode(encode(value)) == expected) }
        """
      Then TestLifter reads no round trip

    Scenario: The two are said to differ
      Given the test file:
        """swift
        final class CoderTests: XCTestCase {
          func testLossy() { XCTAssertNotEqual(decode(encode(value)), value) }
        }
        """
      Then TestLifter reads no round trip

    Scenario: The value that comes back is changed before it is compared
      The author puts the stamp back because the round trip loses it.

      Given the test file:
        """swift
        @Test func patched() {
          let wire = pack(original)
          var recovered = unpack(wire)
          recovered.stamp = original.stamp
          #expect(recovered == original)
        }
        """
      Then TestLifter reads no round trip

    Scenario: A function undoes itself only when it is given something else
      Given the test file:
        """swift
        @Test func turned() { #expect(rotate(rotate(value, by: 90), by: -90) == value) }
        """
      Then TestLifter reads no round trip

    Scenario: There are more than two calls
      Given the test file:
        """swift
        @Test func three() { #expect(decode(decompress(encode(value))) == value) }
        """
      Then TestLifter reads no round trip

    Scenario: The value is only used to ask something of another one
      The label is what the view already said, not a value made from "Sync Now".

      Given the test file:
        """swift
        @Test func label() throws { #expect(try view.find(text: "Sync Now").string() == "Sync Now") }
        """
      Then TestLifter reads no round trip

    Scenario: Another assertion comes after it
      TestLifter reads the last assertion of a test, and what leads up to it.

      Given the test file:
        """swift
        @Test func two() {
          #expect(decode(encode(value)) == value)
          #expect(encode(value).count == 8)
        }
        """
      Then TestLifter reads no round trip

    Scenario: The value is made by a call, which may give another value the second time
      Given the test file:
        """swift
        @Test func made() { #expect(decode(encode(makeValue())) == makeValue()) }
        """
      Then TestLifter reads no round trip
