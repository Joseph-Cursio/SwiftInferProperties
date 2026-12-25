import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import SwiftInferTemplates
import Testing

/// What a later view-model survey does to the verdicts already in the store.
@Suite("ViewModel verify — evidence already recorded")
struct ViewModelStandingEvidenceTests {

    private static let model = """
    import Observation
    public enum Tab { case first, second }
    @Observable public final class LibraryModel {
        var albums: [String] = []
        var tracks: [String] = []
        var trackCount: Int = 0
        var retryCount: Int = 0
        #if os(macOS)
        var selectedTab: Tab = .first
        #else
        var selectedTab: Tab = .second
        #endif
        public init() {}
        public func clear() { albums = []; tracks = [] }
    }
    """

    private static func withPackage(_ source: String = model, _ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vm-standing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try "// swift-tools-version: 6.1\nimport PackageDescription\nlet package = Package(name: \"P\")"
            .write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try source.write(to: sources.appendingPathComponent("LibraryModel.swift"), atomically: true, encoding: .utf8)
        try body(root)
    }

    private static func survey(
        _ root: URL, _ runner: @escaping ViewModelVerifyInteractionPipeline.VerifyRunner
    ) throws -> String {
        try ViewModelVerifyInteractionSurvey.runLive(
            sourceDirectory: root.appendingPathComponent("Sources/App"), userModuleName: "App",
            packageRoot: root, workdirRoot: root, runner: runner
        )
    }

    private static func outcomes(_ root: URL) -> [VerifyEvidenceOutcome] {
        VerifyEvidenceStore.load(startingFrom: root).log.records.map(\.outcome)
    }

    private struct TimedOut: Error {}

    @Test("a run that fails says so, and leaves the earlier verdict in place")
    func failedRun() throws {
        try Self.withPackage { root in
            _ = try Self.survey(root) { _, _, _ in .bothPass(defaultTrials: 10, edgeTrials: 0, edgeSampled: 0) }
            #expect(Self.outcomes(root) == [.measuredBothPass])
            let text = try Self.survey(root) { _, _, _ in throw TimedOut() }
            #expect(text.contains("(trackCount): ERROR (verifier run failed — TimedOut()"), "\(text)")
            #expect(Self.outcomes(root) == [.measuredBothPass])
        }
    }

    @Test("a verdict from a check that isn't made any more is withdrawn, once, and the survey says so")
    func withdrawn() throws {
        try Self.withPackage { root in
            let candidate = try #require(
                try ViewModelDiscoverer.discover(directory: root.appendingPathComponent("Sources/App")).first
            )
            let retries = ViewModelVerifyInteractionSurvey.suggestions(
                checkedBy: .init(
                    typeName: "LibraryModel", family: "conservation", subject: "retryCount",
                    result: .skipped(reason: "")
                ),
                of: candidate, firstSeenAt: Date(timeIntervalSince1970: 0)
            )
            try #require(retries.count == 1)
            // A model of the same name in another target has the same identity, but not the same file.
            let elsewhere = VerifyEvidence(
                identityHash: retries[0].identity.normalized, template: "conservation", outcome: .measuredBothPass,
                detail: nil, capturedAt: Date(timeIntervalSince1970: 0), swiftInferVersion: "1.160.0",
                excludedActionCount: 0, subjectFingerprint: "another target's file"
            )
            _ = VerifyEvidenceRecorder.record(elsewhere, packageRoot: root)
            let untouched = try Self.survey(root) { _, _, _ in throw TimedOut() }
            #expect(!untouched.contains("withdrew"), "\(untouched)")
            #expect(Self.outcomes(root) == [.measuredBothPass])

            ViewModelVerifyEvidence.record(
                for: retries[0], outcome: .bothPass(defaultTrials: 1, edgeTrials: 0, edgeSampled: 0),
                coverage: .init(total: 1, excluded: []), packageRoot: root
            )
            let first = try Self.survey(root) { _, _, _ in throw TimedOut() }
            #expect(first.contains("withdrew an earlier verdict on LibraryModel.conservation"), "\(first)")
            #expect(Self.outcomes(root) == [.architecturalCoveragePending])
            let second = try Self.survey(root) { _, _, _ in throw TimedOut() }
            #expect(!second.contains("withdrew"), "\(second)")
        }
    }

    /// Its only action starts a task, so no trial can call it. An earlier version did.
    @Test("a verdict on a model with nothing left to drive is withdrawn too")
    func nothingToDrive() throws {
        let racy = """
        import Observation
        @Observable public final class TaskModel {
            var tracks: [String] = []
            var trackCount: Int = 0
            public init() {}
            public func load() { Task { self.tracks.append("x") } }
        }
        """
        try Self.withPackage(racy) { root in
            let candidates = try ViewModelDiscoverer.discover(directory: root.appendingPathComponent("Sources/App"))
            let law = try #require(candidates.first.flatMap {
                ViewModelInteractionAnalyzer.suggestions(for: $0, firstSeenAt: Date(timeIntervalSince1970: 0))
                    .first { $0.family == .conservation }
            })
            ViewModelVerifyEvidence.record(
                for: law, outcome: .bothPass(defaultTrials: 1, edgeTrials: 0, edgeSampled: 0),
                coverage: .init(total: 1, excluded: []), packageRoot: root
            )
            let text = try Self.survey(root) { _, _, _ in throw TimedOut() }
            #expect(text.contains("(trackCount): skipped"), "\(text)")
            #expect(text.contains("withdrew an earlier verdict on TaskModel.conservation"), "\(text)")
            #expect(Self.outcomes(root) == [.architecturalCoveragePending])
        }
    }

    @Test("a selection there is no check for gets a row that says why")
    func uncheckedSelection() throws {
        try Self.withPackage { root in
            let text = try Self.survey(root) { _, _, _ in throw TimedOut() }
            let row = "referential-integrity (selectedTab): skipped — LibraryModel: 'selectedTab' isn't an ID"
            #expect(text.components(separatedBy: row).count == 2, "\(text)")
        }
    }
}
