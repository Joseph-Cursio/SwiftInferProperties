import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// The reach test's helper records a warning where the compiler is 6.3 or later, but a package may build
/// an older swift-testing from source, whose `Issue.record` takes no severity. Accept reads the version
/// the package resolves, and writes the helper without it there (#763).
@Suite("Predicate reach — the swift-testing version the package resolves")
struct PredicateReachTestingVersionTests {

    private static let suggestion = Suggestion(
        templateName: "predicate",
        evidence: [
            Evidence(
                displayName: "isBlank(_:)", signature: "(String) -> Bool",
                location: SourceLocation(file: "F.swift", line: 1, column: 1), qualifiedTypeName: "Text"
            ),
        ],
        score: Score(signals: [Signal(kind: .exactNameMatch, weight: 50, detail: "w")]),
        generator: GeneratorMetadata(source: .todo, confidence: nil, sampling: .notRun),
        explainability: ExplainabilityBlock(whySuggested: [], whyMightBeWrong: []),
        identity: SuggestionIdentity(canonicalInput: "F.swift::isBlank(_:)")
    )

    /// The file accept writes in a package with this `Package.resolved`, or with none.
    private static func accepted(packageResolved: String?) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TestingVersion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try packageResolved?.write(
            to: root.appendingPathComponent("Package.resolved"), atomically: true, encoding: .utf8
        )
        let context = InteractiveTriage.Context(
            prompt: TriageRecordingPromptInput(scriptedLines: []),
            output: TriageRecordingOutput(),
            diagnostics: TriageRecordingDiagnosticOutput(),
            outputDirectory: root,
            dryRun: false,
            packageRoot: root
        )
        let file = try #require(try InteractiveTriage.handleAccept(suggestion: suggestion, context: context))
        return try String(contentsOf: file, encoding: .utf8)
    }

    private static func resolving(_ state: String) -> String {
        #"{"pins":[{"identity":"swift-testing","state":{\#(state)}}],"version":2}"#
    }

    private static let guarded = """
            nonisolated private static func reachNote(_ text: String) {
                #if compiler(>=6.3)
                Issue.record("\\(text)", severity: .warning)
                #else
                withKnownIssue { Issue.record("\\(text)") }
                #endif
            }
        """

    private static let unguarded = """
            nonisolated private static func reachNote(_ text: String) {
                withKnownIssue { Issue.record("\\(text)") }
            }
        """

    @Test(arguments: ["6.2.4", "6.0.0", "0.99.0"])
    func belowTheWarningSeverityTheHelperDoesNotNameIt(version: String) throws {
        let current = try Self.accepted(packageResolved: nil)
        let old = try Self.accepted(packageResolved: Self.resolving(#""version":"\#(version)""#))
        #expect(current.contains(Self.guarded))
        #expect(old == current.replacingOccurrences(of: Self.guarded, with: Self.unguarded))
        #expect(!old.contains("severity"))
    }

    /// Nothing changes for a package that uses the toolchain's library, resolves one that has the severity,
    /// or pins one by branch or revision, whose version isn't known.
    @Test(arguments: [
        #"{"pins":[],"version":2}"#,
        #"{"pins":[{"identity":"swiftpropertylaws","state":{"version":"4.9.3"}}],"version":2}"#,
        resolving(#""version":"6.3.0""#),
        resolving(#""version":"6.4.4""#),
        resolving(#""branch":"main""#),
        resolving(#""revision":"abc""#),
    ])
    func otherwiseTheFileKeepsItsBytes(packageResolved: String) throws {
        #expect(try Self.accepted(packageResolved: packageResolved) == Self.accepted(packageResolved: nil))
    }
}
