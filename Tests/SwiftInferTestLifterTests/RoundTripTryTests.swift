@testable import SwiftInferTestLifter
import Testing

/// Coders usually throw, so most round-trip tests have a `try` in them. Both round-trip detectors
/// read through it: the one for a test that states the law, and the one for a test that refutes it.
@Suite("Round trips with `try` in them")
struct RoundTripTryTests {

    @Test(
        "A stated round trip is read with `try` before any of its calls",
        arguments: [
            "XCTAssertEqual(try decode(encode(value)), value)",
            "XCTAssertEqual(try decode(try encode(value)), value)",
            "XCTAssertEqual(decode(try encode(value)), value)",
            "XCTAssertEqual(value, try decode(encode(value)))",
            "XCTAssertEqual(try? decode(encode(value)), value)",
            "XCTAssertEqual(try! decode(encode(value)), value)",
            "XCTAssertEqual(try coder.decode(coder.encode(value)), value)",
            "#expect(try decode(encode(value)) == value)",
            "#expect(try decode(try encode(value)) == value)",
            "#expect(try value == decode(encode(value)))",
        ]
    )
    func collapsed(assertion: String) {
        let found = AssertAfterTransformDetector.detect(in: Self.slice(assertion))
        #expect(found.map(\.forwardCallee) == ["encode"])
        #expect(found.map(\.backwardCallee) == ["decode"])
    }

    @Test(
        "Each binding can have a `try` of its own",
        arguments: [("try ", "try "), ("try ", ""), ("", "try "), ("try! ", "try? ")]
    )
    func explicit(forward: String, backward: String) {
        let found = AssertAfterTransformDetector.detect(in: Self.slice("""
        let encoded = \(forward)encode(value)
                let decoded = \(backward)decode(encoded)
                XCTAssertEqual(decoded, value)
        """))
        #expect(found.map(\.forwardCallee) == ["encode"])
        #expect(found.map(\.backwardCallee) == ["decode"])
        #expect(found.map(\.recoveredBindingName) == ["decoded"])
    }

    @Test(
        "A refuted round trip is read with `try` too",
        arguments: [
            "XCTAssertNotEqual(try decode(encode(value)), value)",
            "XCTAssertNotEqual(try decode(try encode(value)), value)",
            "#expect(try decode(encode(value)) != value)",
            """
            let encoded = try encode(value)
                    let decoded = try decode(encoded)
                    XCTAssertNotEqual(decoded, value)
            """,
        ]
    )
    func refuted(body: String) {
        let slice = Self.slice(body)
        #expect(AsymmetricAssertionDetector.detect(in: slice) == [
            .roundTrip(forwardCallee: "encode", backwardCallee: "decode"),
        ])
        #expect(AssertAfterTransformDetector.detect(in: slice).isEmpty)
    }

    @Test(
        "`try` doesn't make a round trip of anything else",
        arguments: [
            "XCTAssertEqual(try decode(encode(value)), other)",
            "XCTAssertEqual(try decode(encode(make())), make())",
            "XCTAssertEqual(try decode(value), value)",
            "XCTAssertEqual(try c(b(a(value))), value)",
            "XCTAssertEqual(try await decode(encode(value)), value)",
        ]
    )
    func notARoundTrip(assertion: String) {
        #expect(AssertAfterTransformDetector.detect(in: Self.slice(assertion)).isEmpty)
    }

    @Test(
        "A chain is a round trip when its first call makes a value from `value` alone",
        arguments: [
            "#expect(try Config.encode(value).decode() == value)",
            "#expect(try Coders.Config.encode(value).decode() == value)",
            "#expect(try Config<Int>.encode(value).decode() == value)",
            "#expect(try encode(value).decode() == value)",
            "#expect(try self.encode(value).decode() == value)",
            "#expect(try value.encode().decode() == value)",
        ]
    )
    func chain(assertion: String) {
        let found = AssertAfterTransformDetector.detect(in: Self.slice(assertion))
        #expect(found.map(\.forwardCallee) == ["encode"])
        #expect(found.map(\.backwardCallee) == ["decode"])
    }

    @Test(
        "A question put to a value that was already there isn't a round trip",
        arguments: [
            #"#expect(try view.inspect().find(text: "Sync").string() == "Sync")"#,
            "#expect(try view.find(text: value).string() == value)",
            "#expect(try! promise.futureResult.unwrap(orReplace: 42).wait() == 42)",
            "#expect(view.find(text: value).string() == value)",
            """
            let found = try view.find(text: value)
                    let shown = try found.string()
                    XCTAssertEqual(shown, value)
            """,
        ]
    )
    func question(body: String) {
        #expect(AssertAfterTransformDetector.detect(in: Self.slice(body)).isEmpty)
    }

    private static func slice(_ body: String) -> SlicedTestBody {
        SlicerTestHelper.sliceFirstBody(in: """
        import XCTest
        final class T: XCTestCase {
            func testRoundTrip() async throws {
                \(body)
            }
        }
        """)
    }
}
