import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// PROTOTYPE — the `@Observable` verify survey: resolve every supported family
/// predicate per candidate, verify via the M1′ pipeline (injected runner), and
/// render verdicts. (Observable Carrier milestone, Slice 4.)
@Suite("ViewModelVerifyInteractionSurvey (prototype)")
struct ViewModelVerifyInteractionSurveyTests {

    private static let workdir = URL(fileURLWithPath: "/tmp/vm-survey-unit")

    /// A value-membership refint candidate: `selected: Set<Int>` over
    /// `items: [Int]` — the shape `ViewModelRefintResolver` matches.
    private static func refintCandidate(_ typeName: String) -> ViewModelCandidate {
        ViewModelCandidate(
            location: SourceLocation(file: "\(typeName).swift", line: 1, column: 1),
            typeName: typeName,
            observability: .observableMacro,
            stateFields: [
                .init(name: "items", typeText: "[Int]", isMutable: true),
                .init(name: "selected", typeText: "Set<Int>", isMutable: true),
            ],
            actions: [
                ViewModelAction(
                    name: "selectAll",
                    parameterTypes: [],
                    isAsync: false,
                    isThrows: false,
                    mutatesStateDirectly: true,
                    parameters: []
                ),
            ]
        )
    }

    @Test("verdict maps outcomes to promotion labels")
    func verdictLabels() {
        typealias Step = ViewModelVerifyInteractionPipeline.StepResult
        #expect(ViewModelVerifyInteractionSurvey.verdict(
            .ran(.bothPass(defaultTrials: 100, edgeTrials: 0, edgeSampled: 0), coverage: .init(total: 1, excluded: []))
        ) == "VERIFIED (100 trials)")
        #expect(ViewModelVerifyInteractionSurvey.verdict(
            .ran(
                .defaultFails(.init(trial: 3, input: "s", forwardResult: "", inverseResult: "", shrink: nil)),
                coverage: .init(total: 1, excluded: [])
            )
        ) == "REFUTED (trial 3)")
        let skippedLabel = ViewModelVerifyInteractionSurvey.verdict(
            Step.skipped(reason: "requires args")
        )
        #expect(skippedLabel.hasPrefix("skipped"))
    }

    @Test("surveys every resolvable candidate × family, VERIFIED on a passing runner")
    func surveysAndVerifies() {
        let runner: ViewModelVerifyInteractionPipeline.VerifyRunner = { _, _, _ in
            .bothPass(defaultTrials: 100, edgeTrials: 0, edgeSampled: 0)
        }
        let entries = ViewModelVerifyInteractionSurvey.run(
            candidates: [Self.refintCandidate("BModel"), Self.refintCandidate("AModel")],
            identifiable: IdentifiableResolver(typeDecls: []),
            sourceFiles: [],
            workdir: Self.workdir,
            runner: runner
        )
        // At least the referential-integrity family resolves for each candidate.
        #expect(entries.contains { $0.typeName == "AModel" && $0.family == "referential-integrity" })
        #expect(entries.contains { $0.typeName == "BModel" && $0.family == "referential-integrity" })
        // Deterministic order: candidate name ascending.
        #expect(entries.first?.typeName == "AModel")

        let render = ViewModelVerifyInteractionSurvey.render(target: "App", entries: entries)
        #expect(render.contains("ViewModel interaction verify — App"))
        #expect(render.contains("AModel.referential-integrity (selected): VERIFIED (100 trials)"))
    }

    @Test("empty survey renders the no-carriers note")
    func emptyRender() {
        let render = ViewModelVerifyInteractionSurvey.render(target: "App", entries: [])
        #expect(render.contains("no verifiable @Observable carriers"))
    }

    @Test("runLive returns empty (no build) for a directory with no @Observable carriers")
    func runLiveEmptyForNoCarriers() throws {
        let empty = FileManager.default.temporaryDirectory
            .appendingPathComponent("vm-survey-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        let rendered = try ViewModelVerifyInteractionSurvey.runLive(
            sourceDirectory: empty,
            userModuleName: "AppCore",
            packageRoot: empty,
            workdirRoot: empty
        )
        #expect(rendered.isEmpty)
    }

    @Test("a selection that can't be checked is listed as skipped, with the reason")
    func surveyListsDeclinedSelections() {
        let candidate = ViewModelCandidate(
            location: SourceLocation(file: "M.swift", line: 1, column: 1),
            typeName: "Model",
            observability: .observableMacro,
            stateFields: [
                .init(name: "selectedTrackID", typeText: "Int?", isMutable: true),
                .init(name: "tracks", typeText: "[Track]", isMutable: true),
            ],
            actions: []
        )
        let entries = ViewModelVerifyInteractionSurvey.run(
            candidates: [candidate],
            identifiable: IdentifiableResolver(typeDecls: []),
            sourceFiles: [],
            workdir: Self.workdir
        ) { _, _, _ in
            .error(reason: "a declined selection must not be built")
        }
        let render = ViewModelVerifyInteractionSurvey.render(target: "App", entries: entries)
        #expect(render.contains("Model.referential-integrity (selectedTrackID): skipped — "), "\(render)")
        #expect(render.contains("isn't declared in this target"), "\(render)")
    }

    /// Two selections used to be one ambiguous verdict that was never recorded.
    @Test("each selection's verdict is recorded under its own suggestion")
    func foldsBackPerSelection() {
        let fields = ["albums": "[Album]", "selectedAlbumID": "Int?", "selectedTrackID": "Int?", "tracks": "[Track]"]
        let candidate = ViewModelCandidate(
            location: SourceLocation(file: "M.swift", line: 1, column: 1),
            typeName: "Model",
            observability: .observableMacro,
            stateFields: fields.sorted { $0.key < $1.key }
                .map { .init(name: $0.key, typeText: $0.value, isMutable: true) },
            actions: []
        )
        let entry = ViewModelVerifyInteractionSurvey.Entry(
            typeName: "Model",
            family: "referential-integrity",
            subject: "selectedTrackID",
            result: .ran(
                .bothPass(defaultTrials: 100, edgeTrials: 0, edgeSampled: 0),
                coverage: .init(total: 1, excluded: [])
            )
        )
        let folded = ViewModelVerifyInteractionSurvey.foldBack(candidates: [candidate], entries: [entry])
        #expect(folded.unpairable.isEmpty)
        #expect(folded.paired.map(\.suggestion.predicate).allSatisfy { $0.contains("'selectedTrackID'") })
        #expect(folded.paired.count == 1)
    }

    /// #756 — the survey asked the refint resolver without an `IdentifiableResolver`,
    /// so a selected ID over a list was never checked. Drives `runLive`, which is
    /// what `--all` calls; the runner refutes only a stub that carries the keyed check.
    @Test("runLive checks a selected ID against the list it indexes")
    func runLiveResolvesKeyedSelection() throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("vm-survey-keyed-\(UUID().uuidString)")
        // Named after the module, as most packages are.
        let root = parent.appendingPathComponent("Playlists")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        // The element type is declared in another file than the model.
        try "public struct Track: Identifiable { public let id: Int }"
            .write(to: root.appendingPathComponent("Track.swift"), atomically: true, encoding: .utf8)
        try """
        @Observable public final class GhostPlaylistModel {
            public var tracks: [Track] = []
            public var selectedTrackID: Int?
            public init() {}
            public func selectGhost() { selectedTrackID = 999 }
        }
        """.write(to: root.appendingPathComponent("Model.swift"), atomically: true, encoding: .utf8)
        let rendered = try ViewModelVerifyInteractionSurvey.runLive(
            sourceDirectory: root,
            userModuleName: "Playlists",
            packageRoot: root,
            workdirRoot: root
        ) { stub, _, workdir in
            guard workdir.lastPathComponent != "Playlists" else {
                return .error(reason: "SwiftPM would confuse the workdir with the user's package")
            }
            guard stub.contains("probe.tracks.contains { $0.id == probe.selectedTrackID! }") else {
                return .error(reason: "no keyed check in the stub")
            }
            return .defaultFails(.init(trial: 0, input: "", forwardResult: "", inverseResult: "", shrink: nil))
        }
        #expect(rendered.contains("GhostPlaylistModel.referential-integrity (selectedTrackID): REFUTED"), "\(rendered)")
    }
}
