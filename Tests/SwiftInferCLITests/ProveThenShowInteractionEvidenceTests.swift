import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// What `prove-then-show --surface interaction` does with a real run, before the renderer sees it.
@Suite("ProveThenShow interaction — from a run to the rows")
struct ProveThenShowInteractionEvidenceTests {

    // MARK: - A refutation keeps its cause through both disclosure folds

    private static let candidate = ReducerCandidate(
        location: "Sources/App/Router.swift:1",
        enclosingTypeName: "Router",
        functionName: "body",
        signatureShape: .inoutStateActionReturnsEffect,
        stateTypeName: "Router.State",
        actionTypeName: "Router.Action",
        carrierKind: .tca,
        actionCases: [ActionCaseInfo(name: "closeMenu")]
    )

    /// A run that trapped at sequence 7, rendered as a `.likely` pick.
    private static func rendered(stderr: String) -> String {
        let parsed = InteractionVerifyOutcomeParser.parseRunOutput(
            binaryExitCode: 5,
            stdout: "",
            stderr: "\(ActionSequenceStubEmitter.traceCurrentSequenceMarker) 7\n\(stderr)"
        )
        let folded = VerifyInteractionPipeline.foldSeedTraceDisclosure(
            VerifyInteractionPipeline.foldPartialExplorationDisclosure(
                parsed,
                coverage: ActionCoverage(of: candidate, family: .idempotence, alphabet: [])
            ),
            seedTraceCount: 2
        )
        let suggestion = InteractionInvariantSuggestion(
            identity: SuggestionIdentity(canonicalInput: "idempotence::Router.body"),
            family: .idempotence,
            reducerQualifiedName: "Router.body",
            reducerLocation: "Sources/App/Router.swift:1",
            stateTypeName: "Router.State",
            actionTypeName: "Router.Action",
            predicate: ".closeMenu",
            score: 40,
            tier: .likely,
            whySuggested: [],
            whyMightBeWrong: [],
            firstSeenAt: Date(timeIntervalSince1970: 1_770_000_000)
        )
        return ProveThenShowRenderer.render(interactionEntries: [.init(suggestion: suggestion, result: folded)])
    }

    @Test("a likely pick whose own check failed lands under EXPECTED TO HOLD")
    func invariantFailureIsExpectedToHold() {
        let out = Self.rendered(stderr: ActionSequenceStubEmitter.invariantViolationMarker)
        #expect(out.contains("Expected-to-hold 1 · Disproven 0"), "\(out)")
        #expect(out.contains("! idempotence  Router.body   [counterexample: failing action-sequence #7]"), "\(out)")
    }

    @Test("a trap in the subject's own code does not")
    func subjectTrapStaysDisproven() {
        let out = Self.rendered(stderr: "Fatal error: Index out of range")
        #expect(out.contains("Expected-to-hold 0 · Disproven 1"), "\(out)")
    }

    // MARK: - View models

    @Test("surveying the reducers leaves a view model's measured verdict in place")
    func reducerSurveyKeepsViewModelEvidence() async throws {
        let root = try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { root in
            let copy = root.appendingPathExtension("kept")
            try FileManager.default.copyItem(at: root, to: copy)
            return copy
        }
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(VerifyEvidenceStore.load(startingFrom: root).log.records.map(\.outcome) == [.measuredBothPass])

        _ = try await VerifyInteractionSurvey.collectEntries(
            targets: ["App"], familyFilter: nil, workingDirectory: root, userModuleName: "App"
        )
        let after = VerifyEvidenceStore.load(startingFrom: root).log.records
        #expect(after.map(\.outcome) == [.measuredBothPass], "\(after)")
    }

    /// A model that can be run, one that can't be constructed, and a presenter. No reducers, so
    /// nothing here starts a build.
    private static func render(
        outcome: VerifyOutcome, family: String? = nil
    ) async throws -> (text: String, evidence: [VerifyEvidence]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pts-vm-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "// swift-tools-version: 6.1\nimport PackageDescription\nlet package = Package(name: \"P\")"
            .write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try """
        import Observation
        @Observable public final class PlayerModel {
            var presentedSheet: String?
            var presentedAlert: String?
            public init() {}
            public func reset() { presentedSheet = nil; presentedAlert = nil }
            public func rename(_ name: String) { presentedAlert = name }
        }
        @Observable public final class SealedModel {
            var presentedSheet: String?
            var presentedAlert: String?
            public init(token: Int) {}
            public func close() { presentedSheet = nil }
        }
        protocol ProfileViewProtocol { func display(_ text: String) }
        final class ProfilePresenter {
            private var count: Int = 0
            private let view: ProfileViewProtocol
            init(view: ProfileViewProtocol) { self.view = view }
            func refresh() { count += 1; view.display("hi") }
        }
        """.write(to: sources.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        let survey = try await ProveThenShowInteractionSurvey.collect(
            target: "App", familyFilter: family, workingDirectory: root, userModuleName: "App", maxParallel: 1
        ) { _, _, _ in outcome }
        #expect(survey.warnings.isEmpty, "\(survey.warnings)")
        return (
            ProveThenShowRenderer.render(interactionEntries: survey.entries),
            VerifyEvidenceStore.load(startingFrom: root).log.records
        )
    }

    @Test("a view model's own survey decides its row; what nothing can check is Unverifiable, and says why")
    func viewModelRows() async throws {
        let (text, evidence) = try await Self.render(
            outcome: .bothPass(defaultTrials: 100, edgeTrials: 0, edgeSampled: 0)
        )
        #expect(text.contains("✓ cardinality  PlayerModel\n"), "\(text)")
        #expect(text.contains("? cardinality  SealedModel   (SealedModel: not zero-arg constructible"), "\(text)")
        #expect(text.contains("? idempotence  PlayerModel   (unsupported-template: no view-model check"), "\(text)")
        #expect(
            text.contains("? output-determinism  ProfilePresenter   (unsupported-template: no command verifies"),
            "\(text)"
        )
        #expect(text.contains("Inconclusive 0"), "\(text)")
        #expect(text.contains("no composer for the template 3"), "\(text)")
        #expect(evidence.map(\.outcome) == [.measuredBothPass], "\(evidence)")
    }

    @Test("a refuted view model names its failing sequence, and a failed build keeps only its last lines")
    func viewModelFailures() async throws {
        let refuted = try await Self.render(
            outcome: .defaultFails(trial: 4, input: "", forwardResult: "", inverseResult: "")
        )
        #expect(refuted.text.contains("✗ cardinality  PlayerModel   [counterexample: failing action-sequence #4]"))

        let log = "build failed: " + (1...40).map { "line \($0)" }.joined(separator: "\n")
        let broken = try await Self.render(outcome: .error(reason: log))
        #expect(broken.text.contains("· cardinality  PlayerModel   (line 33 "), "\(broken.text)")
    }

    @Test("--family narrows the view models too")
    func familyFilter() async throws {
        let (text, evidence) = try await Self.render(
            outcome: .bothPass(defaultTrials: 1, edgeTrials: 0, edgeSampled: 0), family: "conservation"
        )
        #expect(text.contains("No interaction identities"), "\(text)")
        #expect(evidence.isEmpty)
    }

    @Test("verify-interaction --all counts only the evidence it recorded")
    func surveyFooter() {
        let suggestion = InteractionInvariantSuggestion(
            identity: SuggestionIdentity(canonicalInput: "cardinality::PlayerModel"), family: .cardinality,
            reducerQualifiedName: "PlayerModel", reducerLocation: "/x.swift:1", stateTypeName: "PlayerModel",
            actionTypeName: "PlayerModel", predicate: "p", score: 30, tier: .possible, whySuggested: [],
            whyMightBeWrong: [], firstSeenAt: Date(timeIntervalSince1970: 1_770_000_000)
        )
        let text = VerifyInteractionSurvey.render(target: "App", family: nil, entries: [
            .init(suggestion: suggestion, result: .init(outcome: .architecturalCoveragePending), isReducer: false),
        ])
        #expect(text.contains("Identities: 1\n"))
        #expect(text.contains("(0 identities)"), "\(text)")
    }
}
