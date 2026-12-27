import SwiftInferCore

/// The comparison of two results that hold floating-point numbers (#764): `==` part by part, with
/// two NaNs counting as the same number.
///
/// **There is no tolerance**, unlike `approximateEqualityHelper`. The determinism law makes the same
/// call twice, so a difference in the last bit is a difference: summing a dictionary's values in
/// hash order gives exactly that, and it is what the law is there to find. The reference oracle
/// compares a subject with a separate `_reference` the same way, as it did with `==`: inside a
/// container the two have to agree to the last bit.
extension LiftedTestEmitter {

    /// The expression that is true when `lhs` and `rhs`, both of `shape`, are the same result.
    static func numericEquality(_ lhs: String, _ rhs: String, shape: NumericResultShape) -> String {
        switch shape {
        case .plain:
            return "\(lhs) == \(rhs)"

        case .number:
            return "sameNumber(\(lhs), \(rhs))"

        case .elements(let inner):
            return "sameElements(\(lhs), \(rhs)) { \(numericEquality("$0", "$1", shape: inner)) }"

        case .values(let inner):
            return "sameValues(\(lhs), \(rhs)) { \(numericEquality("$0", "$1", shape: inner)) }"

        case .optional(let inner):
            return "sameOptional(\(lhs), \(rhs)) { \(numericEquality("$0", "$1", shape: inner)) }"

        case .tuple(let parts):
            let comparisons = parts.enumerated().map { index, part in
                // `==` here would be one overloaded operator per element, joined by `&&`: with three
                // or more, the compiler gives up on the expression.
                part == .plain
                    ? "samePlain($0.\(index), $1.\(index))"
                    : numericEquality("$0.\(index)", "$1.\(index)", shape: part)
            }
            return "sameParts(\(lhs), \(rhs)) { \(comparisons.joined(separator: " && ")) }"
        }
    }

    /// The declarations `numericEquality` calls for `shape`, and no others.
    ///
    /// Each is `nonisolated`: they become methods of the test's struct, which a target with
    /// `.defaultIsolation(MainActor)` puts on the main actor, and the property closure is not there.
    static func numericEqualityHelpers(for shape: NumericResultShape) -> String {
        let used = helperNames(for: shape)
        return numericHelpers.filter { used.contains($0.name) }.map(\.source).joined(separator: "\n")
    }

    private static func helperNames(for shape: NumericResultShape) -> Set<String> {
        switch shape {
        case .plain: []
        case .number: ["sameNumber"]
        case .elements(let inner): helperNames(for: inner).union(["sameElements"])
        case .values(let inner): helperNames(for: inner).union(["sameValues"])
        case .optional(let inner): helperNames(for: inner).union(["sameOptional"])

        case .tuple(let parts):
            parts.reduce(into: ["sameParts"]) { names, part in
                names.formUnion(part == .plain ? ["samePlain"] : helperNames(for: part))
            }
        }
    }

    private static let numericHelpers: [(name: String, source: String)] = [
        ("sameNumber", """

            /// Equal, or both NaN, which `==` says is not equal to itself.
            nonisolated private func sameNumber<Value: FloatingPoint>(_ lhs: Value, _ rhs: Value) -> Bool {
                lhs == rhs || (lhs.isNaN && rhs.isNaN)
            }
            """),
        ("samePlain", """

            nonisolated private func samePlain<Value: Equatable>(_ lhs: Value, _ rhs: Value) -> Bool {
                lhs == rhs
            }
            """),
        ("sameElements", """

            nonisolated private func sameElements<Elements: Collection>(
                _ lhs: Elements,
                _ rhs: Elements,
                by same: (Elements.Element, Elements.Element) -> Bool
            ) -> Bool {
                lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { same($0, $1) }
            }
            """),
        ("sameValues", """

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
            """),
        ("sameOptional", """

            nonisolated private func sameOptional<Wrapped>(
                _ lhs: Wrapped?,
                _ rhs: Wrapped?,
                by same: (Wrapped, Wrapped) -> Bool
            ) -> Bool {
                guard let lhs, let rhs else { return lhs == nil && rhs == nil }
                return same(lhs, rhs)
            }
            """),
        ("sameParts", """

            nonisolated private func sameParts<Parts>(
                _ lhs: Parts,
                _ rhs: Parts,
                by same: (Parts, Parts) -> Bool
            ) -> Bool {
                same(lhs, rhs)
            }
            """),
    ]
}
