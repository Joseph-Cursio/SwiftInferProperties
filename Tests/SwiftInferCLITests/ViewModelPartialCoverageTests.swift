import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import SwiftInferTemplates
import Synchronization
import Testing

/// A pass that couldn't call every action says which ones, and never counts as a whole-alphabet pass.
///
/// Every view-model record used to claim 0 excluded actions, so a pass that never called
/// `present(_ url: URL)` lifted cardinality past the pin that exists for exactly that case. These
/// drive `runLive` and then the scoring `discover-interaction` applies, with a canned pass.
@Suite("ViewModel partial coverage — disclosed, recorded, and not promoted")
struct ViewModelPartialCoverageTests {

    private static let families = ["referential-integrity", "cardinality", "biconditional", "conservation"]
    private static let gated: [InteractionInvariantFamily] = [.cardinality, .biconditional]

    /// One invariant of each family, plus the actions a test adds.
    private static func model(actions: String) -> String {
        """
        import Observation
        public struct Track: Identifiable { public let id: Int }
        @Observable
        public final class PlayerModel {
            var presentedSheet: String?
            var presentedAlert: String?
            var isLoading: Bool = false
            var loadingToken: Int?
            var tracks: [Track] = []
            var trackCount: Int = 0
            var selectedTrackID: Int?
            public init() {}
            public func reset() { presentedSheet = nil; presentedAlert = nil; selectedTrackID = nil }
            \(actions)
        }
        """
    }

    private struct Survey {
        let rows: [String]
        let render: String
        let records: [VerifyEvidence]
        let graded: [InteractionInvariantSuggestion]
        let stubs: [String]
    }

    private static func survey(
        actions: String,
        outcome: VerifyOutcome = .bothPass(defaultTrials: 100, edgeTrials: 0, edgeSampled: 0)
    ) throws -> Survey {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vm-partial-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "// swift-tools-version: 6.1\nimport PackageDescription\nlet package = Package(name: \"P\")"
            .write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try model(actions: actions)
            .write(to: sources.appendingPathComponent("PlayerModel.swift"), atomically: true, encoding: .utf8)

        let stubs = Mutex<[String]>([])
        let render = try ViewModelVerifyInteractionSurvey.runLive(
            sourceDirectory: sources, userModuleName: "App", packageRoot: root, workdirRoot: root
        ) { stub, _, _ in
            stubs.withLock { $0.append(stub) }
            return outcome
        }
        let records = VerifyEvidenceStore.load(startingFrom: root).log.records
        let suggestions = try ViewModelDiscoverer.discover(directory: sources).flatMap {
            ViewModelInteractionAnalyzer.suggestions(for: $0, firstSeenAt: Date(timeIntervalSince1970: 0))
        }
        let graded = InteractionVerifyEvidenceScoring.applied(
            to: suggestions,
            evidenceByIdentity: Dictionary(records.map { ($0.identityHash, $0) }) { _, latest in latest },
            currentFingerprintByIdentity: InteractionSubjectFingerprint.byIdentity(for: suggestions)
        )
        return Survey(
            rows: render.split(separator: "\n").map(String.init).filter { $0.hasPrefix("  PlayerModel.") },
            render: render,
            records: records,
            graded: graded,
            stubs: stubs.withLock { $0 }
        )
    }

    /// The three ways an action is left out: a payload no generator makes, `async`, and `throws`.
    private static let partialActions = """
    public func present(_ url: URL) { presentedSheet = url.path }
            public func load() async { isLoading = true }
            public func save() throws { trackCount = tracks.count }
    """
    private static let disclosure = "partial exploration: explored 1 of 4 action types "
        + "(excluded: load (async), save (throws), present (non-generatable payload))"

    @Test("every family's VERIFIED row names the actions no trial could call", arguments: families)
    func rowsDisclose(family: String) throws {
        let survey = try Self.survey(actions: Self.partialActions)
        let row = try #require(survey.rows.first { $0.contains("PlayerModel.\(family)") }, "\(survey.rows)")
        #expect(row.hasSuffix("VERIFIED (100 trials) — \(Self.disclosure)"), "\(row)")
    }

    @Test("an action that changes state only through a private helper is named when it can't be called")
    func helperOnlyActionIsDisclosed() throws {
        let survey = try Self.survey(actions: """
        public func load() async { begin() }
                private func begin() { isLoading = true }
        """)
        #expect(survey.rows.count == Self.families.count)
        #expect(survey.rows.allSatisfy { $0.hasSuffix("explored 1 of 2 action types (excluded: load (async))") })
    }

    /// The survey imports the module and calls each action without waiting. `refresh` raced its own
    /// `Task`, and naming any of the others in the stub stopped the whole model from building.
    @Test("an action the stub can't call is left out by name, and never written into the stub", arguments: [
        ("public func act() { Task { await finish() } }\nprivate func finish() async { isLoading = true }",
         "act (starts a Task)"),
        ("public func act() { finish(); Task { [weak self] in self?.finish() } }\n"
            + "private func finish() { isLoading = true }", "act (starts a Task)"),
        ("func act() { finish() }\nprivate func finish() { isLoading = true }", "act (not public)"),
        ("@MainActor public func act() { finish() }\nprivate func finish() { isLoading = true }", "act (@MainActor)"),
        ("public func act(then done: @escaping () -> Void) { finish() }\nprivate func finish() { isLoading = true }",
         "act (non-generatable payload)"),
        ("@AudioActor public func act() { finish() }\nprivate func finish() { isLoading = true }",
         "act (on a global actor)"),
        ("@available(*, unavailable) public func act() { finish() }\nprivate func finish() { isLoading = true }",
         "act (unavailable)"),
        ("#if os(iOS)\npublic func act() { finish() }\n#endif\nprivate func finish() { isLoading = true }",
         "act (not compiled in this build)"),
        ("public enum Mode { case on }\npublic func act(_ mode: Mode) { finish() }\n"
            + "private func finish() { isLoading = true }", "act (non-generatable payload)"),
    ])
    func uncallableActions(members: String, excluded: String) throws {
        let survey = try Self.survey(actions: members)
        #expect(survey.rows.count == Self.families.count)
        #expect(survey.rows.allSatisfy {
            $0.hasSuffix("explored 1 of 2 action types (excluded: \(excluded))")
        }, "\(survey.rows)")
        #expect(survey.stubs.count == Self.families.count)
        #expect(survey.stubs.allSatisfy { !$0.contains("model.act(") && !$0.contains("case act") })
    }

    @Test("the evidence records the real count and names the actions")
    func evidenceDiscloses() throws {
        let records = try Self.survey(actions: Self.partialActions).records
        #expect(Set(records.map(\.template)) == Set(Self.families))
        for record in records {
            #expect(record.excludedActionCount == 3)
            #expect(record.detail == "MVVM view-model verify | \(Self.disclosure)")
        }
    }

    @Test("a partial pass leaves the pinned families at Possible; a full one still lifts them", arguments: gated)
    func partialPassKeepsThePin(family: InteractionInvariantFamily) throws {
        let partial = try Self.survey(actions: Self.partialActions)
        let pinned = try #require(partial.graded.first { $0.family == family })
        #expect(pinned.tier == .possible)
        #expect(pinned.whySuggested.contains { $0.contains(Self.disclosure) })

        let full = try Self.survey(actions: "public func rename(_ name: String) { presentedAlert = name }")
        #expect(try #require(full.graded.first { $0.family == family }).tier == .verified)
    }

    @Test("a pass with nothing excluded reads as it did before")
    func fullCoverageIsUnchanged() throws {
        let survey = try Self.survey(actions: "public func rename(_ name: String) { presentedAlert = name }")
        #expect(survey.rows.count == Self.families.count)
        #expect(survey.rows.allSatisfy { $0.hasSuffix("VERIFIED (100 trials)") }, "\(survey.rows)")
        #expect(survey.records.allSatisfy { $0.excludedActionCount == 0 && $0.detail == "MVVM view-model verify" })
    }

    /// The footer says recorded verdicts get re-tiered, which these two don't.
    @Test("the survey says which partial passes stay at Possible")
    func surveyNamesThePinnedRows() throws {
        let partial = try Self.survey(actions: Self.partialActions).render
        for family in Self.families {
            let isPinned = Self.gated.map(\.rawValue).contains(family)
            #expect(partial.contains("PlayerModel.\(family) stays at Possible") == isPinned, "\(partial)")
        }
        let full = try Self.survey(actions: "public func rename(_ name: String) { presentedAlert = name }").render
        #expect(!full.contains("stays at Possible"))
    }

    @Test("an excluded overload is told apart from the one that was driven")
    func overloadsAreDistinct() throws {
        let survey = try Self.survey(actions: """
        public func select(_ index: Int) { selectedTrackID = index }
                public func select(_ id: UUID) { selectedTrackID = 0 }
        """)
        #expect(survey.rows.allSatisfy { $0.contains("(excluded: select(UUID) (non-generatable payload))") })
        #expect(survey.rows.count == Self.families.count)
    }

    @Test("a run that didn't build isn't recorded as having explored anything")
    func errorsClaimNoExploration() throws {
        let survey = try Self.survey(actions: Self.partialActions, outcome: .error(reason: "build failed"))
        #expect(survey.records.count == Self.families.count)
        #expect(survey.records.allSatisfy { $0.detail == "MVVM view-model verify" && $0.excludedActionCount == 3 })
    }

    /// A counterexample needs no caveat in the row, but the record still says what was driven.
    @Test("a refutation still suppresses, whatever was excluded")
    func refutationStands() throws {
        let failure = VerifyOutcome.defaultFails(
            .init(trial: 3, input: "", forwardResult: "", inverseResult: "", shrink: nil)
        )
        let survey = try Self.survey(actions: Self.partialActions, outcome: failure)
        #expect(survey.rows.count == Self.families.count)
        #expect(survey.rows.allSatisfy { $0.hasSuffix("REFUTED (trial 3)") }, "\(survey.rows)")
        #expect(survey.records.count == Self.families.count)
        for record in survey.records {
            #expect(record.excludedActionCount == 3)
            #expect(record.detail == "MVVM view-model verify | \(Self.disclosure)")
        }
        #expect(survey.graded.filter { Self.gated.contains($0.family) }.allSatisfy { $0.tier == .suppressed })
    }
}
