import Gherkin
import SwiftInferCore
import SwiftInferTemplates

/// The steps of templates/idempotence.feature.
extension InferSteps {
    private static let suggestionHeader = ["function", "score", "tier"]

    static func defineIdempotenceSteps(in registry: inout StepRegistry<InferWorld>) throws {
        try registry.define("the project's vocabulary has the idempotence verb {string}") { world, context in
            world.idempotenceVerbs.append(try string(context.arguments[0]))
        }
        try registry.define("these functions get an idempotence suggestion:") { world, context in
            let table = try context.dataTable()
            try expectHeader(suggestionHeader, of: table)
            let actual = try idempotenceSuggestions(in: world).map { suggestion in
                [suggestion.functionName, "\(suggestion.score.total)", suggestion.score.tierLabel]
            }
            try expectEqual(
                rows: actual,
                Array(table.rows.dropFirst()),
                what: "The idempotence suggestions",
                header: suggestionHeader
            )
        }
        try registry.define("no function gets an idempotence suggestion") { world, _ in
            let names = try idempotenceSuggestions(in: world).map { "\($0.functionName), \($0.score.tierLabel)" }
            try expect(names.isEmpty, "These get one: \(names.joined(separator: "; ")).")
        }
        try registry.define("the signals behind {string} are:") { world, context in
            let name = try string(context.arguments[0])
            let suggestion = try idempotenceSuggestion(for: name, in: world)
            let table = try context.dataTable()
            try expectHeader(signalHeader, of: table)
            try expectEqual(
                rows: suggestion.score.signals.map { [words(for: $0.kind), signed($0.weight)] },
                Array(table.rows.dropFirst()),
                what: "The signals behind \"\(name)\"",
                header: signalHeader
            )
        }
    }

    /// The idempotence suggestions `discover` has for the scenario's file, in the order of the file. A suppressed one
    /// is never shown, so it is left out.
    private static func idempotenceSuggestions(in world: InferWorld) throws -> [Suggestion] {
        let corpus = FunctionScanner.scanCorpus(source: try world.requireSource(), file: "Demo.swift")
        try expect(!corpus.summaries.isEmpty, "The Swift file has no function for discover to read.")
        return TemplateRegistry.discover(
            in: corpus.summaries,
            identities: corpus.identities,
            typeDecls: corpus.typeDecls,
            vocabulary: Vocabulary(idempotenceVerbs: world.idempotenceVerbs)
        )
        .filter { $0.templateName == "idempotence" && $0.score.tier != .suppressed }
        .sorted { ($0.evidence.first?.location.line ?? 0) < ($1.evidence.first?.location.line ?? 0) }
    }

    /// The one idempotence suggestion for `name`. Two functions can have the same name, and then either could be meant,
    /// so it fails.
    static func idempotenceSuggestion(for name: String, in world: InferWorld) throws -> Suggestion {
        let suggestions = try idempotenceSuggestions(in: world)
        let named = suggestions.filter { $0.functionName == name }
        guard let suggestion = named.first else {
            let names = suggestions.map(\.functionName).joined(separator: ", ")
            throw StepFailure("\"\(name)\" gets no idempotence suggestion. These do: \(names).")
        }
        try expect(named.count == 1, "\(named.count) functions named \"\(name)\" get an idempotence suggestion.")
        return suggestion
    }

    /// A kind of signal as a feature writes it: `exactNameMatch` is `exact name match`.
    private static func words(for kind: Signal.Kind) -> String {
        kind.rawValue.reduce(into: "") { words, character in
            words += character.isUppercase ? " \(character.lowercased())" : String(character)
        }
    }

    private static func signed(_ weight: Int) -> String {
        weight > 0 ? "+\(weight)" : "\(weight)"
    }
}

extension Suggestion {
    /// The function the suggestion is about, as `discover` prints it.
    var functionName: String { evidence.first?.displayName ?? "" }
}
