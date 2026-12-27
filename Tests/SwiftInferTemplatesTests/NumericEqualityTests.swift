import Foundation
@testable import SwiftInferCore
@testable import SwiftInferTemplates
import Testing

/// #764 — two results that hold floating-point numbers are compared part by part, so that a NaN
/// equals itself and every real difference still shows.
///
/// The declarations at the end are the emitted ones, held verbatim: `helpersAreTheEmittedOnes`
/// checks that, and the other tests call them.
@Suite("Numeric equality — NaN equals itself, and nothing else is forgiven")
struct NumericEqualityTests {

    @Test("the shape is read from the spelling", arguments: [
        ("Double", .number), ("[Double]", .elements(.number)), ("Array<CGFloat>", .elements(.number)),
        ("Swift.ArraySlice<Swift.Double>", .elements(.number)), ("[[Float]]", .elements(.elements(.number))),
        ("Double?", .optional(.number)), ("Optional<[Double]>", .optional(.elements(.number))),
        ("[Int: Double]", .values(.number)), ("Dictionary<String, [Float80]>", .values(.elements(.number))),
        ("(Double, Double)", .tuple([.number, .number])), ("(name: String, size: Double)", .tuple([.plain, .number])),
        ("([Double])", .elements(.number)), ("sending [Double]", .elements(.number)),
    ] as [(String, NumericResultShape)])
    func shape(spelling: String, expected: NumericResultShape) {
        #expect(NumericResultShape(typeText: spelling) == expected)
    }

    /// Each compares with `==`, as before. `(Double, Double)!` is force-unwrapped by it.
    @Test("no number in the spelling means no shape", arguments: [
        "Int", "[String]", "(Int, String)", "Set<Double>", "[Double: Int]", "Point", "[TimeInterval]",
        "Complex<Double>", "(Double) -> Double", "Other.Array<Double>", "(Double, Double)!", "Box<Double>",
        "[Double", "",
    ])
    func noShape(spelling: String) {
        #expect(NumericResultShape(typeText: spelling) == nil)
    }

    @Test("a throwing call's result gains one Optional at most")
    func asOptional() {
        #expect(NumericResultShape.number.asOptional == .optional(.number))
        #expect(NumericResultShape.optional(.number).asOptional == .optional(.number))
    }

    @Test("only the helpers the comparison calls are written")
    func helpersUsed() {
        let shape = NumericResultShape.elements(.number)
        let comparison = LiftedTestEmitter.numericEquality("a", "b", shape: shape)
        #expect(comparison == "sameElements(a, b) { sameNumber($0, $1) }")
        let helpers = LiftedTestEmitter.numericEqualityHelpers(for: shape)
        #expect(helpers.contains("func sameElements") && helpers.contains("func sameNumber"))
        #expect(!helpers.contains("func sameValues") && !helpers.contains("func sameParts"))
        #expect(!helpers.contains("func sameOptional"))
    }

    /// Joining an `==` per element with `&&` is what the compiler gives up on.
    @Test("a tuple's other elements are compared by a call, not an operator")
    func plainTupleElements() {
        let comparison = LiftedTestEmitter.numericEquality("a", "b", shape: .tuple([.plain, .number]))
        #expect(comparison == "sameParts(a, b) { samePlain($0.0, $1.0) && sameNumber($0.1, $1.1) }")
    }

    /// `==` finds the shared storage; no lookup finds a NaN key.
    @Test("one stored dictionary with a NaN key equals itself")
    func sharedDictionary() {
        let stored = [Double.nan: 1.0]
        #expect(sameValues(stored, stored) { sameNumber($0, $1) })
    }

    @Test("the declarations tested here are the emitted ones")
    func helpersAreTheEmittedOnes() throws {
        let shape = NumericResultShape.tuple([.plain, .elements(.number), .values(.number), .optional(.number)])
        let emitted = LiftedTestEmitter.numericEqualityHelpers(for: shape)
        let lines = emitted.components(separatedBy: "\n").map { $0.isEmpty ? "" : "    " + $0 }
        let indented = lines.joined(separator: "\n")
        #expect(try String(contentsOf: URL(fileURLWithPath: #filePath), encoding: .utf8).contains(indented))
    }

    @Test("a NaN equals itself wherever it sits")
    func nanEqualsItself() {
        #expect(sameNumber(Double.nan, .nan))
        #expect(sameElements([1, .nan], [1, Double.nan]) { sameNumber($0, $1) })
        #expect(sameValues(["a": Double.nan], ["a": .nan]) { sameNumber($0, $1) })
        #expect(sameOptional(Double.nan, .nan) { sameNumber($0, $1) })
        #expect(sameOptional(nil, Double?.none) { sameNumber($0, $1) })
        #expect(sameParts((1, Double.nan), (1, .nan)) { samePlain($0.0, $1.0) && sameNumber($0.1, $1.1) })
    }

    @Test("a real difference is still a difference, down to the last bit")
    func differencesShow() {
        #expect(!sameNumber(1.0, 1.0.nextUp))
        #expect(!sameNumber(Double.nan, 1))
        #expect(!sameElements([Double.nan, 1], [.nan, 2]) { sameNumber($0, $1) })
        #expect(!sameElements([Double.nan, 1], [1, .nan]) { sameNumber($0, $1) })
        #expect(!sameElements([Double.nan], [.nan, .nan]) { sameNumber($0, $1) })
        #expect(!sameValues(["a": Double.nan], ["b": .nan]) { sameNumber($0, $1) })
        #expect(!sameValues(["a": Double.nan], ["a": 1]) { sameNumber($0, $1) })
        #expect(!sameValues(["a": Double.nan], ["a": .nan, "b": 1]) { sameNumber($0, $1) })
        #expect(!sameOptional(Double.nan, nil) { sameNumber($0, $1) })
        #expect(!sameParts((1, Double.nan), (2, .nan)) { samePlain($0.0, $1.0) && sameNumber($0.1, $1.1) })
    }

    /// Equal, or both NaN, which `==` says is not equal to itself.
    nonisolated private func sameNumber<Value: FloatingPoint>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs || (lhs.isNaN && rhs.isNaN)
    }

    nonisolated private func samePlain<Value: Equatable>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs
    }

    nonisolated private func sameElements<Elements: Collection>(
        _ lhs: Elements,
        _ rhs: Elements,
        by same: (Elements.Element, Elements.Element) -> Bool
    ) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { same($0, $1) }
    }

    /// `==` first: it holds for one stored dictionary with a NaN key, which no lookup finds.
    nonisolated private func sameValues<Key, Value: Equatable>(
        _ lhs: [Key: Value],
        _ rhs: [Key: Value],
        by same: (Value, Value) -> Bool
    ) -> Bool {
        if lhs == rhs { return true }
        return lhs.count == rhs.count && lhs.allSatisfy { key, value in
            rhs[key].map { same(value, $0) } ?? false
        }
    }

    nonisolated private func sameOptional<Wrapped>(
        _ lhs: Wrapped?,
        _ rhs: Wrapped?,
        by same: (Wrapped, Wrapped) -> Bool
    ) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return same(lhs, rhs)
    }

    nonisolated private func sameParts<Parts>(
        _ lhs: Parts,
        _ rhs: Parts,
        by same: (Parts, Parts) -> Bool
    ) -> Bool {
        same(lhs, rhs)
    }
}
