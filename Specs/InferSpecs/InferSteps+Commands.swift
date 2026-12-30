import Foundation
import Gherkin

/// The steps that run `swift-infer` as a user does, and say what it printed, wrote and exited with.
extension InferSteps {
    static func defineCommandSteps(in registry: inout StepRegistry<InferWorld>) throws {
        try registry.define("the file {string}:") { world, context in
            try world.write(context.docString().content, to: string(context.arguments[0]))
        }
        try registry.define("the file {string} is changed to:") { world, context in
            try world.change(string(context.arguments[0]), to: context.docString().content)
        }
        try registry.define("I run {string}") { world, context in
            try run(string(context.arguments[0]), in: world)
        }
        try registry.define("I run {string} and answer {string}") { world, context in
            // One answer to a line, and then the end of the input.
            let answers = try string(context.arguments[1]).components(separatedBy: ", ")
            try run(string(context.arguments[0]), in: world, input: answers.joined(separator: "\n") + "\n")
        }
        try registry.define("it exits with {int}") { world, context in
            let run = try world.requireRun()
            try expectEqual(
                "\(run.exitCode)", context.arguments[0].text, what: "The exit status. It said:\n\(run.errors)\nIt"
            )
        }
        try registry.define("it fails") { world, _ in
            let run = try world.requireRun()
            try expect(run.exitCode != 0, "It exited with 0. It said:\n\(run.said)")
        }
        try registry.define("running it again prints the same") { world, _ in
            let first = try world.requireRun()
            let second = try BuiltTool.run(first.arguments, in: world.packageForCommand(), input: first.input)
            try expectEqual(second.output, first.output, what: "The second output")
            try expectEqual(second.errors, first.errors, what: "What the second said on standard error")
        }
        try defineSuggestionSteps(in: &registry)
        try defineDecisionSteps(in: &registry)
        try definePrintingSteps(in: &registry)
        try defineFileSteps(in: &registry)
    }

    private static func run(_ command: String, in world: InferWorld, input: String = "") throws {
        let words = command.split(separator: " ").map(String.init)
        guard words.first == BuiltTool.name else {
            throw StepFailure("\"\(command)\" doesn't start with \(BuiltTool.name), the one program a scenario runs.")
        }
        // An option can have its value in the same word, as in `--output=Tests/Suites.swift`.
        let paths = words.flatMap { $0.components(separatedBy: "=") }
        try expect(
            !paths.contains { $0.hasPrefix("/") || $0.components(separatedBy: "/").contains("..") },
            "\"\(command)\" names a path outside the package."
        )
        world.lastRun = try BuiltTool.run(Array(words.dropFirst()), in: world.packageForCommand(), input: input)
    }

    // MARK: - Suggestions

    private static let suggestionHeader = ["rule", "functions", "score", "tier"]

    private static func defineSuggestionSteps(in registry: inout StepRegistry<InferWorld>) throws {
        try registry.define("it suggests:") { world, context in
            let table = try context.dataTable()
            let header = table.header ?? []
            try expect(
                header.first == "rule" && header == suggestionHeader.filter(header.contains),
                "The table's columns are \(suggestionHeader.joined(separator: ", ")), in that order. All but the first "
                    + "can be left out."
            )
            let rows = try succeeded(world).suggestions().map { suggestion in
                zip(suggestionHeader, [suggestion.rule, suggestion.functions, suggestion.score, suggestion.tier])
                    .filter { header.contains($0.0) }.map(\.1)
            }
            try expectEqual(
                rows: rows, Array(table.rows.dropFirst()), what: "The suggestions", header: header
            )
        }
        try registry.define("it suggests nothing") { world, _ in
            let run = try succeeded(world)
            let suggestions = try run.suggestions()
            try expect(
                suggestions.isEmpty,
                "It suggests \(suggestions.map { "\($0.rule) of \($0.functions)" }.joined(separator: "; "))."
            )
            // Help and a summary have no suggestion in them either, so it must say that there are none.
            try expect(
                run.output.contains("0 suggestions.") || run.output.contains("0 interaction-invariant suggestions"),
                "It doesn't say that there are none. It said:\n\(run.said)"
            )
        }
        try registry.define("the reasons for the {word} of {string} are:") { world, context in
            let suggestion = try suggestion(context.arguments, in: world)
            try expectEqual(
                suggestion.reasons.joined(separator: "\n"), context.docString().content, what: "The reasons"
            )
        }
        try registry.define("the doubts about the {word} of {string} include {string}") { world, context in
            let suggestion = try suggestion(context.arguments, in: world)
            let words = try string(context.arguments[2])
            try expect(
                suggestion.doubts.contains { $0.contains(words) },
                "None does. They are:\n\(suggestion.doubts.joined(separator: "\n"))"
            )
        }
        try registry.define("the identity of the {word} of {string} is {word}") { world, context in
            try expectEqual(
                suggestion(context.arguments, in: world).identity, context.arguments[2].text, what: "The identity"
            )
        }
    }

    /// The one suggestion of a rule, the first argument, for some functions, the second.
    private static func suggestion(
        _ arguments: [ParameterValue], in world: InferWorld
    ) throws -> CommandRun.PrintedSuggestion {
        let (rule, functions) = (arguments[0].text, try string(arguments[1]))
        let suggestions = try succeeded(world).suggestions()
        let matches = suggestions.filter { $0.rule == rule && $0.functions == functions }
        guard let match = matches.first, matches.count == 1 else {
            throw StepFailure(
                "\(matches.isEmpty ? "No" : "More than one") suggestion is the \(rule) of \(functions). There are: "
                    + suggestions.map { "\($0.rule) of \($0.functions)" }.joined(separator: "; ")
            )
        }
        return match
    }

    /// The last run, which must have succeeded: a command that failed suggests nothing.
    private static func succeeded(_ world: InferWorld) throws -> CommandRun {
        let run = try world.requireRun()
        try expect(run.exitCode == 0, "It exited with \(run.exitCode), and said:\n\(run.errors)")
        return run
    }

    // MARK: - Decisions

    /// A record in a decisions file, as far as the steps read it: `decisions.json` names the rule's template, and
    /// `interaction-decisions.json` its family.
    private struct RecordedDecision: Decodable {
        let template: String?
        let family: String?
        let decision: String
    }

    private static func defineDecisionSteps(in registry: inout StepRegistry<InferWorld>) throws {
        let header = ["rule", "decision"]
        try registry.define("the decisions in {string} are:") { world, context in
            let table = try context.dataTable()
            try expectHeader(header, of: table)
            let file = try world.requireRun().file(string(context.arguments[0]))
            let whole = try JSONSerialization.jsonObject(with: Data(file.utf8)) as? [String: Any]
            let records = try JSONDecoder().decode(
                [RecordedDecision].self, from: JSONSerialization.data(withJSONObject: whole?["records"] ?? [])
            )
            let rows = try records.map { record in
                guard let rule = record.template ?? record.family else {
                    throw StepFailure("A decision doesn't say which rule it is about:\n\(file)")
                }
                return [rule, record.decision]
            }
            try expectEqual(rows: rows, Array(table.rows.dropFirst()), what: "The decisions", header: header)
        }
    }

    // MARK: - What it prints

    private static func definePrintingSteps(in registry: inout StepRegistry<InferWorld>) throws {
        try registry.define("it says {string}") { world, context in
            let (run, words) = (try world.requireRun(), try string(context.arguments[0]))
            try expect(run.said.contains(words), "It doesn't. It said:\n\(run.said)")
        }
        try registry.define("it says:") { world, context in
            let (run, words) = (try world.requireRun(), try context.docString().content)
            try expect(run.said.contains(words), "It doesn't. It said:\n\(run.said)")
        }
        try registry.define("it prints:") { world, context in
            try expectEqual(
                world.requireRun().output.trimmingCharacters(in: .newlines),
                context.docString().content,
                what: "What it printed"
            )
        }
        try registry.define("it doesn't say {string}") { world, context in
            let (run, words) = (try world.requireRun(), try string(context.arguments[0]))
            try expect(!run.said.isEmpty, "It said nothing at all.")
            try expect(!run.said.contains(words), "It does. It said:\n\(run.said)")
        }
    }

    // MARK: - What it writes

    private static func defineFileSteps(in registry: inout StepRegistry<InferWorld>) throws {
        let header = ["file", "change"]
        try registry.define("it changes these files:") { world, context in
            let table = try context.dataTable()
            try expectHeader(header, of: table)
            try expectEqual(
                rows: world.requireRun().changes, Array(table.rows.dropFirst()), what: "The changes", header: header
            )
        }
        try registry.define("it changes no file") { world, _ in
            let changes = try world.requireRun().changes
            try expect(
                changes.isEmpty, "It does: \(changes.map { "\($0[0]) is \($0[1])" }.joined(separator: ", "))."
            )
        }
        try registry.define("the file {string} has:") { world, context in
            let file = try world.requireRun().file(string(context.arguments[0]))
            try expect(file.contains(context.docString().content), "It doesn't. It is:\n\(file)")
        }
        try registry.define("the file {string} doesn't have {string}") { world, context in
            let file = try world.requireRun().file(string(context.arguments[0]))
            try expect(!file.contains(string(context.arguments[1])), "It does. It is:\n\(file)")
        }
    }
}
