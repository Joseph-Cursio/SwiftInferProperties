import Foundation
import Gherkin
import SwiftInferCLI
import SwiftInferCore

/// Keeps what a command prints, rather than printing it among the test results.
private final class Recorder: DiscoverOutput, DiagnosticOutput {
    private(set) var output: [String] = []
    private(set) var diagnostics: [String] = []

    func write(_ text: String) {
        output.append(text)
    }

    func writeDiagnostic(_ text: String) {
        diagnostics.append(text)
    }
}

/// The steps of drift/warnings.feature.
extension InferSteps {
    static func defineDriftSteps(in registry: inout StepRegistry<InferWorld>) throws {
        try registry.define("the Swift file is changed to:") { world, context in
            try world.change(to: context.docString().content)
        }
        try registry.define("`swift-infer discover --update-baseline` has run") { world, _ in
            try SwiftInferCommand.Discover.run(
                directory: world.packageWithSource().sources,
                output: Recorder(),
                updateBaseline: true,
                diagnostics: Recorder()
            )
        }
        try registry.define("the idempotence suggestion for {string} was {word}") { world, context in
            try decide(context.arguments[1].text, for: string(context.arguments[0]), in: world)
        }
        try registry.define("`swift-infer drift` warns:") { world, context in
            let run = try drift(in: world.packageWithSource())
            try expectEqual(
                run.warnings.joined(separator: "\n"),
                context.docString().content,
                what: "The warnings"
            )
            let count = run.warnings.count
            try expectEqual(
                run.output,
                "\(count) drift warning\(count == 1 ? "" : "s") emitted.",
                what: "What drift says at the end"
            )
        }
        try registry.define("`swift-infer drift` warns of nothing") { world, _ in
            let run = try drift(in: world.packageWithSource())
            try expect(run.warnings.isEmpty, "It warns:\n\(run.warnings.joined(separator: "\n"))")
            try expectEqual(run.output, "No drift detected.", what: "What drift says at the end")
        }
    }

    /// What `swift-infer drift` prints for the package: its warnings, with paths from the package's root, and the line
    /// it ends with.
    private static func drift(in package: DemoPackage) throws -> (warnings: [String], output: String) {
        let recorder = Recorder()
        try SwiftInferCommand.Drift.run(
            directory: package.sources,
            output: recorder,
            diagnostics: recorder
        )
        // On macOS the temporary directory is a link to one under /private, which is how files in it are found.
        let warnings = recorder.diagnostics.map { line in
            ["/private\(package.root.path)/", "\(package.root.path)/"].reduce(line) { shortened, prefix in
                shortened.replacingOccurrences(of: prefix, with: "")
            }
        }
        return (warnings, recorder.output.joined(separator: "\n"))
    }

    /// Records a decision on a suggestion in `.swiftinfer/decisions.json`, as `discover --interactive` does.
    private static func decide(_ name: String, for function: String, in world: InferWorld) throws {
        guard let decision = Decision(rawValue: name) else {
            let known = Decision.allCases.map(\.rawValue).joined(separator: ", ")
            throw StepFailure("There is no decision \"\(name)\". There are: \(known).")
        }
        let suggestion = try idempotenceSuggestion(for: function, in: world)
        let record = DecisionRecord(
            identityHash: suggestion.identity.normalized,
            template: suggestion.templateName,
            scoreAtDecision: suggestion.score.total,
            tier: suggestion.score.tier,
            decision: decision,
            timestamp: Date()
        )
        let root = try world.packageWithSource().root
        try DecisionsLoader.write(Decisions(records: [record]), to: DecisionsLoader.defaultPath(for: root))
    }
}
