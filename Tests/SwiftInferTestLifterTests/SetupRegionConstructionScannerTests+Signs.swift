@testable import SwiftInferTestLifter
import Testing

extension SetupRegionConstructionScannerTests {

    /// #820: `-5` is a minus sign before the literal 5, and the whole call used to be left out.
    @Test("A minus sign is part of its number, and of nothing else")
    func negativeNumbersRecorded() {
        let source = """
        import XCTest
        final class T: XCTestCase {
            func testOffsets() {
                check(Offset(by: 5), Offset(by: -5), Scale(by: -0.5), Scale(by: 1.5))
                check(Offset(by: -step), Offset(by: ~5), Offset(by: -(5)))
            }
        }
        """
        let record = Self.record([source])
        #expect(record.entries(for: "Offset").map(\.observedLiterals) == [[["5"], ["-5"]]])
        #expect(record.entries(for: "Scale").map(\.observedLiterals) == [[["-0.5"], ["1.5"]]])
        #expect(record.entries(for: "Scale").first?.shape.arguments.map(\.kind) == [.float])
    }
}
