import Foundation
import Gherkin

/// What one run of `swift-infer` did. Paths in what it printed start at the package's root.
struct CommandRun {
    /// A suggestion as `discover` prints it.
    struct PrintedSuggestion {
        /// The rule: `round-trip`, `idempotence` and so on.
        let rule: String
        /// The functions and constants it is about, such as `encode(_:), decode(_:)`.
        let functions: String
        /// `75 (Strong)`, in two.
        let score: String
        let tier: String
        /// The lines under `Why suggested:` that aren't the functions, and those under `Why this might be wrong:`.
        let reasons: [String]
        let doubts: [String]
        /// As in `Identity:  0x3184A52016D53F64`, without the `0x`.
        let identity: String
    }

    let arguments: [String]
    /// What it was given to read.
    let input: String
    let exitCode: Int
    let output: String
    let errors: String
    /// The package's files before and after the run, by their paths.
    let before: [String: Data]
    let after: [String: Data]
    /// What it left in the temporary folder it was given, in order.
    let temporaryFiles: [String]

    /// Everything it printed.
    var said: String { output + errors }

    /// The files that are new, changed or gone, in the order of their paths, each with which it is.
    var changes: [[String]] {
        Set(before.keys).union(after.keys).sorted().compactMap { path in
            switch (before[path], after[path]) {
            case (nil, _): [path, "new"]
            case (_, nil): [path, "gone"]
            case let (old, new) where old != new: [path, "changed"]
            default: nil
            }
        }
    }

    func file(_ path: String) throws -> String {
        guard let data = after[path] else {
            throw StepFailure("There is no file \(path). There are: \(after.keys.sorted().joined(separator: ", ")).")
        }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    /// The suggestions printed, in order. One that can't be read fails, rather than being left out.
    func suggestions() throws -> [PrintedSuggestion] {
        // How the commands about an app's state print theirs, which this doesn't read.
        try expect(
            !output.contains("[Interaction-Invariant Suggestion]"), "It suggests rules about state:\n\(output)"
        )
        return try output.components(separatedBy: "[Suggestion]\n").dropFirst().map(Self.suggestion)
    }

    private static func suggestion(in block: String) throws -> PrintedSuggestion {
        let lines = block.components(separatedBy: "\n")
        func value(_ label: String) throws -> String {
            guard let line = lines.first(where: { $0.hasPrefix("\(label):") }) else {
                throw StepFailure("A suggestion has no line \"\(label):\":\n\(block)")
            }
            return line.dropFirst(label.count + 1).trimmingCharacters(in: .whitespaces)
        }
        func list(_ title: String) -> [String] {
            lines.drop { $0 != title }.dropFirst().prefix { !$0.isEmpty }.map { line in
                String(line.trimmingCharacters(in: .whitespaces).dropFirst(2))
            }
        }
        let score = try value("Score")
        guard let parts = score.wholeMatch(of: /(\d+) \((.+)\)/) else {
            throw StepFailure("A score isn't written as 75 (Strong): \(score)")
        }
        let reasons = list("Why suggested:")
        let isPlace = { (line: String) in line.contains(#/ — \S.*\.swift:\d+$/#) }
        return PrintedSuggestion(
            rule: try value("Template"),
            functions: reasons.filter(isPlace).map(name).joined(separator: ", "),
            score: String(parts.1),
            tier: String(parts.2),
            reasons: reasons.filter { !isPlace($0) },
            doubts: list("Why this might be wrong:"),
            identity: String(try value("Identity").dropFirst(2))
        )
    }

    /// `encode(_:)` in `encode(_:) (String) -> String — Sources/Demo/Demo.swift:2`, and `Tally.empty` in
    /// `Tally.empty: Tally — …`.
    private static func name(in place: String) -> String {
        let name = place.prefix { $0 != " " }
        return String(name.hasSuffix(":") ? name.dropLast() : name)
    }
}
