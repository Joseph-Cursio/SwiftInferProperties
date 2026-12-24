import Gherkin
import SwiftInferCore
import SwiftInferTestLifter

/// The steps of the features in testlifter/.
extension InferSteps {
    private static let roundTripHeader = ["test", "forward", "backward"]
    private static let preconditionHeader = ["argument", "precondition", "sites", "suggested generator"]

    static func defineTestLifterSteps(in registry: inout StepRegistry<InferWorld>) throws {
        try registry.define("the test file:") { world, context in
            try world.writeTests(context.docString().content)
        }
        try registry.define("TestLifter reads these round trips:") { world, context in
            let table = try context.dataTable()
            try expectHeader(roundTripHeader, of: table)
            try expectEqual(
                rows: roundTrips(in: world),
                Array(table.rows.dropFirst()),
                what: "The round trips",
                header: roundTripHeader
            )
        }
        try registry.define("TestLifter reads no round trip") { world, _ in
            let found = try roundTrips(in: world).map { "\($0[2])(\($0[1])(x)) in \($0[0])" }
            try expect(found.isEmpty, "It reads \(found.joined(separator: ", ")).")
        }
        try registry.define("TestLifter infers these preconditions of {word}:") { world, context in
            let table = try context.dataTable()
            try expectHeader(preconditionHeader, of: table)
            try expectEqual(
                rows: preconditions(of: context.arguments[0].text, in: world),
                Array(table.rows.dropFirst()),
                what: "The preconditions",
                header: preconditionHeader
            )
        }
        try registry.define("TestLifter infers no precondition of {word}") { world, context in
            let found = try preconditions(of: context.arguments[0].text, in: world).map { "\($0[0]): \($0[1])" }
            try expect(found.isEmpty, "It infers \(found.joined(separator: ", ")).")
        }
    }

    /// Each round trip lifted from the scenario's test file: the test it is in, `f` and `g`.
    private static func roundTrips(in world: InferWorld) throws -> [[String]] {
        try world.requireTests().artifacts.liftedSuggestions.compactMap { lifted in
            guard case let .roundTrip(found) = lifted.pattern else {
                return nil
            }
            return [lifted.origin?.testMethodName ?? "", found.forwardCallee, found.backwardCallee]
        }
    }

    /// Each precondition written above an argument's generator, when TestLifter builds a `typeName` generator from the
    /// scenario's tests. A type the tests never construct would have none whatever TestLifter did, so it fails.
    private static func preconditions(of typeName: String, in world: InferWorld) throws -> [[String]] {
        let tests = try world.requireTests()
        try expect(tests.source.contains("\(typeName)("), "No test constructs a \(typeName).")
        let generator = MockGeneratorSynthesizer.synthesize(
            typeName: typeName,
            record: tests.artifacts.constructionRecord
        )
        return (generator?.preconditionHints ?? []).map { hint in
            [
                hint.argumentLabel ?? "\(hint.position)",
                words(for: hint.pattern),
                "\(hint.siteCount)",
                hint.suggestedGenerator,
            ]
        }
    }

    /// A precondition as a feature writes it.
    private static func words(for pattern: PreconditionPattern) -> String {
        switch pattern {
        case .positiveInt, .positiveDouble: "positive"
        case .nonNegativeInt, .nonNegativeDouble: "not negative"
        case .negativeInt, .negativeDouble: "negative"
        case let .intRange(low, high): "\(low) to \(high)"
        case let .doubleRange(low, high): "\(low) to \(high)"
        case .nonEmptyString: "not empty"
        case let .stringLength(low, high): "\(low) to \(high) characters"
        case let .constantBool(value): "always \(value)"
        }
    }
}
