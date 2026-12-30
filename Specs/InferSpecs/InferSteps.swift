import Gherkin
import SwiftInferCore

/// The steps the features in Specs/Features use, exactly those Specs/STEPS.md lists. A new phrase goes in both.
enum InferSteps {
    static func registry() throws -> StepRegistry<InferWorld> {
        var registry = StepRegistry<InferWorld>()
        try registry.define("a suggestion with these signals:") { world, context in
            try world.suggest(signals(in: context.dataTable()))
        }
        try registry.define("a suggestion whose signals weigh {int} in all") { world, context in
            let weight = try int(context.arguments[0])
            try world.suggest([Signal(kind: .exactNameMatch, weight: weight, detail: "the scenario's total")])
        }
        try registry.define("it scores {int}") { world, context in
            try expectEqual(world.requireScore().total, int(context.arguments[0]), what: "The score")
        }
        try registry.define("its tier is {word}, shown by default: {word}") { world, context in
            let score = try world.requireScore()
            try expectEqual(
                rows: [[score.tierLabel, yesOrNo(score.isVisibleByDefault)]],
                [context.arguments.map(\.text)],
                what: "The tier of a suggestion that scores \(score.total)",
                header: tierHeader
            )
        }
        try registry.define("these are all the tiers, in any order:") { _, context in
            let table = try context.dataTable()
            try expectHeader(tierHeader, of: table)
            let actual = Tier.allCases.map { [$0.label, yesOrNo($0.isVisibleByDefault)] }
            try expectEqual(
                rows: sorted(actual),
                sorted(Array(table.rows.dropFirst())),
                what: "The tiers",
                header: tierHeader
            )
        }
        try registry.define("the Swift file:") { world, context in
            try world.write(context.docString().content)
        }
        try defineIdempotenceSteps(in: &registry)
        try defineTestLifterSteps(in: &registry)
        try defineDriftSteps(in: &registry)
        try defineCommandSteps(in: &registry)
        return registry
    }

    private static let tierHeader = ["tier", "shown by default"]
    static let signalHeader = ["signal", "weight"]

    /// The signals of a table with a `signal` and a `weight` column.
    private static func signals(in table: DataTable) throws -> [Signal] {
        try expectHeader(signalHeader, of: table)
        return try table.rows.dropFirst().map { row in
            Signal(kind: try kind(named: row[0]), weight: try weight(row[1]), detail: row[0])
        }
    }

    /// The kind of signal a feature writes as separate words: `exact name match` is `exactNameMatch`.
    private static func kind(named name: String) throws -> Signal.Kind {
        let words = name.split(separator: " ")
        let rawValue = words.prefix(1).joined() + words.dropFirst().map(\.capitalized).joined()
        guard let kind = Signal.Kind(rawValue: rawValue) else {
            throw StepFailure("There is no signal \"\(name)\": Signal.Kind has no case \"\(rawValue)\".")
        }
        return kind
    }

    /// A signal's weight as a feature writes it: a number, or `veto`.
    private static func weight(_ cell: String) throws -> Int {
        if cell == "veto" {
            return Signal.vetoWeight
        }
        guard let weight = Int(cell) else {
            throw StepFailure("A weight is a whole number, such as +40 or -15, or veto, not \"\(cell)\".")
        }
        return weight
    }

    static func expectHeader(_ header: [String], of table: DataTable) throws {
        try expect(
            table.header == header,
            "The table's columns are \(header.joined(separator: " and ")), in that order."
        )
    }

    private static func int(_ argument: ParameterValue) throws -> Int {
        guard case let .int(value) = argument else {
            throw StepFailure("{int} gives a whole number, not \"\(argument.text)\".")
        }
        return value
    }

    static func string(_ argument: ParameterValue) throws -> String {
        guard case let .string(value) = argument else {
            throw StepFailure("{string} gives text in quotes, not \"\(argument.text)\".")
        }
        return value
    }

    private static func yesOrNo(_ answer: Bool) -> String {
        answer ? "yes" : "no"
    }

    private static func sorted(_ rows: [[String]]) -> [[String]] {
        rows.sorted { $0.lexicographicallyPrecedes($1) }
    }
}
