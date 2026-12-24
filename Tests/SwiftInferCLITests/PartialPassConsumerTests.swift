import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import SwiftInferTemplates
import Testing

/// A pass that left some actions out is recorded as `measured-bothPass`, like a complete one. These
/// drive each command that reads or renders a pass, and check that none calls a partial one complete.
@Suite("Partial passes — no command presents one as complete")
struct PartialPassConsumerTests {

    // MARK: - docc, end to end from a view model with an action no trial can call

    static let everyActionDriven = "public func rename(_ name: String) { presentedAlert = name }"
    private static let oneActionLeftOut = "public func present(_ url: URL) { presentedSheet = url.path }"

    /// Runs the view-model survey with a canned pass, indexes the target, and hands the package
    /// root to `body`.
    static func withVerifiedPackage<T>(actions: String, _ body: (URL) throws -> T) throws -> T {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("docc-partial-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "// swift-tools-version: 6.1\nimport PackageDescription\nlet package = Package(name: \"P\")"
            .write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try """
        import Observation
        @Observable
        public final class PlayerModel {
            var presentedSheet: String?
            var presentedAlert: String?
            public init() {}
            public func reset() { presentedSheet = nil; presentedAlert = nil }
            \(actions)
        }
        """.write(to: sources.appendingPathComponent("PlayerModel.swift"), atomically: true, encoding: .utf8)

        _ = try ViewModelVerifyInteractionSurvey.runLive(
            sourceDirectory: sources, userModuleName: "App", packageRoot: root, workdirRoot: root
        ) { _, _, _ in .bothPass(defaultTrials: 100, edgeTrials: 0, edgeSampled: 0) }
        let now = "2026-12-23T00:00:00Z"
        let entries = try SwiftInferCommand.DiscoverInteraction
            .collectSuggestions(target: "App", workingDirectory: root)
            .map { SwiftInferCommand.Index.buildInteractionEntry(from: $0, decisionsByHash: [:], now: now) }
        try IndexStore.save(
            IndexStore.Index(updatedAt: now, entries: [], interactionEntries: entries),
            to: IndexStore.defaultPath(for: root)
        )
        return try body(root)
    }

    /// The text of every page `docc` writes for the package.
    private static func doccPages(actions: String) throws -> [String] {
        try withVerifiedPackage(actions: actions) { root in
            try SwiftInferCommand.Docc.parse(["--directory", root.path]).run()
            let output = root.appendingPathComponent(".swiftinfer/docc")
            guard FileManager.default.fileExists(atPath: output.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
                .map { try String(contentsOf: $0, encoding: .utf8) }
        }
    }

    @Test("docc publishes a pass over every action, and not one that left an action out")
    func doccLeavesPartialPassesOut() throws {
        let full = try Self.doccPages(actions: Self.everyActionDriven)
        #expect(full.contains { $0.contains("Mutual exclusion") }, "\(full)")

        let partial = try Self.doccPages(actions: Self.oneActionLeftOut)
        #expect(partial.isEmpty, "\(partial)")
    }

    @Test("docc tells the author which invariant it left out, and which actions were never tried")
    func doccNamesWhatItWithheld() throws {
        try Self.withVerifiedPackage(actions: Self.oneActionLeftOut) { root in
            let path = IndexStore.defaultPath(for: root)
            let loaded = IndexStore.load(from: path, nowTimestamp: "2026-12-23T00:00:00Z")
            let evidence = VerifyEvidenceStore.load(startingFrom: root).log
            let current = Dictionary(uniqueKeysWithValues: evidence.records.map {
                ($0.identityHash, $0.subjectFingerprint ?? "")
            })
            let gate = DoccPageBuilder.gate(evidence, index: loaded.index, currentFingerprints: current)
            let withheld = DoccPageBuilder.withheld(in: loaded.index, notes: gate.partial)
            #expect(withheld.count == 1)
            let note = SwiftInferCommand.Docc.withheldNote(partial: withheld.map(\.line), stale: [])
            #expect(note.contains("Left out 1 invariant that passed without fully trying every action:"))
            #expect(note.contains("cardinality  PlayerModel"))
            let leftOut = "explored 1 of 2 action types (excluded: present (non-generatable payload))"
            #expect(note.contains(leftOut), "\(note)")
        }
    }

    @Test("docc reports a page of its own that it would no longer write, and no one else's")
    func doccReportsStalePages() throws {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("docc-stale-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        func property(_ container: String) -> DoccProperty {
            DoccProperty(container: container, headline: "Mutual exclusion", consequence: "c")
        }
        let withheld = ["Router", "Written", "Rewritten", "Absent"].map(property)
        try DoccPageBuilder.write(DoccPageBuilder.pages(from: [property("Router"), property("Rewritten")]), to: output)
        try "# ``Written`` by hand".write(
            to: output.appendingPathComponent("Written.md"), atomically: true, encoding: .utf8
        )
        let stale = SwiftInferCommand.Docc.stalePages(
            withheld: withheld, pages: DoccPageBuilder.pages(from: [property("Rewritten")]), outputDir: output
        )
        #expect(stale.map(\.lastPathComponent) == ["Router.md"])
    }

    // MARK: - The split every reader of the log shares

    private static func record(_ hash: String, excluded: Int?, detail: String? = nil) -> VerifyEvidence {
        VerifyEvidence(
            identityHash: hash, template: "idempotence", outcome: .measuredBothPass, detail: detail,
            capturedAt: Date(timeIntervalSince1970: 1_780_000_000), swiftInferVersion: "1.160.0",
            excludedActionCount: excluded, subjectFingerprint: unchanged
        )
    }

    private static let unchanged = "F0"

    /// `A` is algebraic; `B` to `D` are interaction rows. All four records say `idempotence`,
    /// which is a template on both surfaces, so the record alone can't tell them apart.
    private static let index: IndexStore.Index = {
        let stamp = "2026-12-23T00:00:00Z"
        return IndexStore.Index(
            updatedAt: stamp,
            entries: [
                SemanticIndexEntry(
                    identityHash: "0xA", templateName: "idempotence", score: 90, tier: "Strong",
                    primaryFunctionName: "f(_:)", location: "/x.swift:1", firstSeenAt: stamp, lastSeenAt: stamp,
                    typeName: "T"
                ),
            ],
            interactionEntries: ["B", "C", "D"].map {
                InteractionIndexEntry(
                    identityHash: "0x\($0)", family: "idempotence", reducerQualifiedName: "R\($0).body",
                    stateTypeName: "State", actionTypeName: "Action", predicate: "p", location: "/r.swift:1",
                    score: 40, tier: "Likely", firstSeenAt: stamp, lastSeenAt: stamp
                )
            }
        )
    }()
    private static let log = VerifyEvidenceLog(records: [
        record("A", excluded: nil), record("B", excluded: 0),
        record("C", excluded: 1, detail: "totalRuns=1024 clean=1024 | \(disclosure)"), record("D", excluded: nil),
    ])

    @Test("a missing count is complete for an algebraic law and partial for an interaction")
    func missingCountDependsOnTheSurface() {
        let passes = Self.log.passes(in: Self.index)
        #expect(passes.complete.map(\.identityHash) == ["A", "B"])
        #expect(passes.partial.map(\.identityHash) == ["C", "D"])
        let current = ["A", "B", "C", "D"].reduce(into: [:]) { $0[$1] = Self.unchanged }
        let gate = DoccPageBuilder.gate(Self.log, index: Self.index, currentFingerprints: current)
        #expect(gate.verified == ["A", "B"])
        #expect(gate.partial.keys.sorted() == ["C", "D"])
    }

    @Test("report counts partial passes apart and names what each left out")
    func reportDiscloses() {
        let out = ReportRenderer.render(index: Self.index, evidence: Self.log, insights: [])
        #expect(out.contains("Proven 4 (2 partial) · Disproven 0"), "\(out)")
        #expect(out.contains("~ idempotence  C  — totalRuns=1024 clean=1024 | \(Self.disclosure)"), "\(out)")
        #expect(out.contains("~ idempotence  D  — the run didn't record which actions it left out"), "\(out)")

        let complete = VerifyEvidenceLog(records: [Self.record("A", excluded: nil), Self.record("B", excluded: 0)])
        let clean = ReportRenderer.render(index: Self.index, evidence: complete, insights: [])
        #expect(clean.contains("Proven 2 · Disproven 0"), "\(clean)")
        #expect(!clean.contains("artial"), "\(clean)")
    }

    @Test("accept-check-interaction names the actions a still-passing invariant left out")
    func acceptCheckDiscloses() {
        let partial = SwiftInferCommand.AcceptCheckInteraction
            .classify(verifyOutcome: Self.cleanRun(cases: Self.partialCases))
        #expect(partial.kind == .stillPasses)
        #expect(partial.detail == "bothPass — \(Self.disclosure)")

        let full = SwiftInferCommand.AcceptCheckInteraction
            .classify(verifyOutcome: Self.cleanRun(cases: Self.fullCases))
        #expect(full.detail == "bothPass")
    }

    // MARK: - prove-then-show, from a reducer with an action the verifier can't construct

    /// A clean run over `cases`, through the fold that `verify-interaction` applies.
    private static func cleanRun(cases: [ActionCaseInfo]) -> InteractionVerifyOutcomeParser.Result {
        VerifyInteractionPipeline.foldPartialExplorationDisclosure(
            InteractionVerifyOutcomeParser.parseRunOutput(
                binaryExitCode: 0,
                stdout: "\(ActionSequenceStubEmitter.cleanOutcomeMarker) totalRuns=1024 clean=1024\n"
            ),
            coverage: ActionCoverage(of: router(.tca, cases: cases), family: .cardinality, alphabet: [])
        )
    }

    private static func router(_ carrier: ReducerCarrierKind, cases: [ActionCaseInfo] = []) -> ReducerCandidate {
        ReducerCandidate(
            location: "Sources/App/Router.swift:1",
            enclosingTypeName: "Router",
            functionName: "body",
            signatureShape: .inoutStateActionReturnsEffect,
            stateTypeName: "Router.State",
            actionTypeName: "Router.Action",
            carrierKind: carrier,
            actionCases: cases
        )
    }

    private static let fullCases = [ActionCaseInfo(name: "closeMenu"), ActionCaseInfo(name: "openMenu")]
    private static let partialCases = fullCases + [ActionCaseInfo(name: "child", payloadTypes: ["Child.Action"])]
    private static let disclosure = "partial exploration: explored 2 of 3 action types (excluded: child)"

    private static func proveThenShow(_ result: InteractionVerifyOutcomeParser.Result) -> String {
        let suggestion = InteractionInvariantSuggestion(
            identity: SuggestionIdentity(canonicalInput: "cardinality::Router.body"),
            family: .cardinality,
            reducerQualifiedName: "Router.body",
            reducerLocation: "Sources/App/Router.swift:1",
            stateTypeName: "Router.State",
            actionTypeName: "Router.Action",
            predicate: "p",
            score: 30,
            tier: .possible,
            whySuggested: [],
            whyMightBeWrong: [],
            firstSeenAt: Date(timeIntervalSince1970: 1_770_000_000)
        )
        return ProveThenShowRenderer.render(interactionEntries: [.init(suggestion: suggestion, result: result)])
    }

    /// Nothing is excluded: `loaded` is sent, but only ever as `.failure`.
    private static let partlyTriedCases = fullCases
        + [ActionCaseInfo(name: "loaded", payloadTypes: ["Result<String, any Error>"])]

    @Test("an action sent in one form only makes the pass partial, for the count and for the reader")
    func partlyTriedActionIsPartial() {
        let result = Self.cleanRun(cases: Self.partlyTriedCases)
        #expect(result.excludedActionCount == 1)
        #expect(result.coverage?.disclosure
            == "partial exploration: explored 3 of 3 action types (partly tried: loaded (only .failure))")
        #expect(Self.proveThenShow(result).contains("Proven 1 (1 partial) ·"))

        let both = Self.cleanRun(cases: Self.partlyTriedCases + Self.partialCases.suffix(1))
        #expect(both.excludedActionCount == 2)
        #expect(both.coverage?.disclosure == "partial exploration: explored 3 of 4 action types "
            + "(excluded: child; partly tried: loaded (only .failure))")
    }

    @Test("outside TCA a payload means a hand-written allCases, so the pass is partial")
    func handWrittenAllCasesIsPartial() {
        let close = ActionCaseSpec(name: "close", parameters: [])
        let loaded = ActionCaseSpec(name: "loaded", parameters: [ActionParam(label: nil, type: "Bool")])
        let router = Self.router(.elmStyle)

        let partial = ActionCoverage(of: router, family: .cardinality, alphabet: [close, loaded])
        #expect(partial.notFullyTried == 1)
        #expect(partial.disclosure == "partial exploration: explored 2 of 2 action types "
            + "(partly tried: loaded (only the forms in allCases))")

        #expect(ActionCoverage(of: router, family: .cardinality, alphabet: [close]).disclosure == nil)
    }

    @Test("an Action whose cases weren't found is not full coverage, except for a law about none of them")
    func unfoundCasesArePartial() {
        let router = Self.router(.elmStyle)
        let unfound = ActionCoverage(of: router, family: .cardinality, alphabet: [])
        #expect(unfound.notFullyTried == 1)
        #expect(unfound.disclosure == "partial exploration: explored 1 of 1 action types "
            + "(partly tried: Router.Action (its cases weren't found))")

        let tap = ActionCaseSpec(name: "tap", parameters: [ActionParam(label: nil, type: "Int")])
        #expect(ActionCoverage(of: router, family: .unknownActionIsNoOp, alphabet: []).disclosure == nil)
        #expect(ActionCoverage(of: router, family: .unknownActionIsNoOp, alphabet: [tap]).disclosure == nil)
    }

    @Test("prove-then-show names the actions a proven row left out")
    func proveThenShowDiscloses() {
        let partial = Self.proveThenShow(Self.cleanRun(cases: Self.partialCases))
        #expect(partial.contains("✓ cardinality  Router.body   (\(Self.disclosure))"), "\(partial)")
        #expect(partial.contains("Proven 1 (1 partial) ·"), "\(partial)")

        let full = Self.proveThenShow(Self.cleanRun(cases: Self.fullCases))
        #expect(full.contains("✓ cardinality  Router.body\n"), "\(full)")
        #expect(full.contains("Proven 1 ·"), "\(full)")
    }
}
