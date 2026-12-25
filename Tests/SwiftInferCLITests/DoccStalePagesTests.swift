import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// `docc` tells the author to delete a page. It has to be right about which.
@Suite("docc — pages from an earlier run")
struct DoccStalePagesTests {

    private static func entry(_ name: String, state: String) -> InteractionIndexEntry {
        InteractionIndexEntry(
            identityHash: "0x\(name)", family: "cardinality", reducerQualifiedName: name, stateTypeName: state,
            actionTypeName: "Action", predicate: "about \(name)", location: "/r.swift:1", score: 40, tier: "Likely",
            firstSeenAt: "", lastSeenAt: ""
        )
    }

    private static func index(_ entries: InteractionIndexEntry...) -> IndexStore.Index {
        IndexStore.Index(updatedAt: "", entries: [], interactionEntries: entries)
    }

    private static func log(_ names: String...) -> VerifyEvidenceLog {
        VerifyEvidenceLog(records: names.map {
            VerifyEvidence(
                identityHash: $0, template: "cardinality", outcome: .measuredDefaultFails, detail: nil,
                capturedAt: Date(timeIntervalSince1970: 1_780_000_000), swiftInferVersion: "1.160.0"
            )
        })
    }

    /// The pages for every law of `index`, whatever the evidence says.
    private static func pages(_ index: IndexStore.Index) -> [DoccPage] {
        DoccPageBuilder.pages(
            from: DoccPageBuilder.verifiedProperties(in: index, verified: Set(index.interactionEntries.map {
                DoccPageBuilder.normalizeHash($0.identityHash)
            }))
        )
    }

    /// What is called stale of `written`, with the evidence of `log`, when this run writes `now`.
    private static func stale(
        _ index: IndexStore.Index, _ log: VerifyEvidenceLog, written: [DoccPage], now: [DoccPage] = []
    ) throws -> [String] {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("docc-stale-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        try DoccPageBuilder.write(written, to: output)
        return DoccPageBuilder.stalePages(index: index, log: log, pages: now, outputDir: output)
            .map(\.lastPathComponent)
    }

    @Test("a page whose laws were all measured, and that isn't written now, is stale")
    func measured() throws {
        let index = Self.index(Self.entry("Router.body", state: "State"), Self.entry("Kept.body", state: "State"))
        let pages = Self.pages(index)
        #expect(try Self.stale(index, Self.log("Router.body", "Kept.body"), written: pages, now: [pages[0]])
            == ["Router.md"])
    }

    @Test("a page with a law nothing is recorded for is left alone")
    func unmeasured() throws {
        let index = Self.index(Self.entry("Router.body", state: "State"), Self.entry("Router.other", state: "State"))
        #expect(try Self.stale(index, Self.log("Router.body"), written: Self.pages(index)).isEmpty)
        #expect(try Self.stale(index, Self.log(), written: Self.pages(index)).isEmpty, "evidence that couldn't be read")
    }

    @Test("the places view models' invariants once went are stale, but not another package's page of the same name")
    func formerPlaces() throws {
        let index = Self.index(
            Self.entry("PlayerModel", state: "PlayerModel"), Self.entry("Screen.Model", state: "Screen.Model")
        )
        let log = Self.log("PlayerModel", "Screen.Model")
        func moved(_ entry: InteractionIndexEntry, to container: String?) -> DoccProperty {
            let property = DoccPageBuilder.interactionProperty(entry)
            return DoccProperty(
                container: container, headline: property.headline, consequence: property.consequence
            )
        }
        let old = DoccPageBuilder.pages(from: [
            moved(index.interactionEntries[0], to: nil), moved(index.interactionEntries[1], to: "Screen"),
        ])
        #expect(try Self.stale(index, log, written: old, now: Self.pages(index))
            == ["Screen.md", "VerifiedProperties.md"])

        let theirs = DoccPageBuilder.pages(from: [
            DoccProperty(container: nil, headline: "Idempotent", consequence: "Theirs."),
        ])
        #expect(try Self.stale(index, log, written: theirs, now: Self.pages(index)).isEmpty)
    }

    @Test("a page written by hand, or by this run under another case, is left alone")
    func notStale() throws {
        let index = Self.index(Self.entry("Router.body", state: "State"))
        let byHand = [DoccPage(fileName: "Router.md", markdown: "- **Mutual exclusion** — by hand")]
        #expect(try Self.stale(index, Self.log("Router.body"), written: byHand).isEmpty)
        let now = [DoccPage(fileName: "ROUTER.md", markdown: "")]
        #expect(try Self.stale(index, Self.log("Router.body"), written: Self.pages(index), now: now).isEmpty)
    }

    // MARK: - Through the command

    @Test("a refuted law's old page is reported, though nothing was left out of this run")
    func refuted() throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { root in
            let command = try SwiftInferCommand.Docc.parse(["--directory", root.path])
            try command.run()
            let before = try #require(try command.prepare())
            #expect(before.pages.map(\.fileName) == ["PlayerModel.md"])
            #expect(before.warnings.isEmpty, "\(before.warnings)")

            let passed = try #require(VerifyEvidenceStore.load(startingFrom: root).log.records.first)
            _ = VerifyEvidenceRecorder.record(
                VerifyEvidence(
                    identityHash: passed.identityHash, template: passed.template, outcome: .measuredDefaultFails,
                    detail: nil, capturedAt: passed.capturedAt, swiftInferVersion: passed.swiftInferVersion,
                    excludedActionCount: 0, subjectFingerprint: passed.subjectFingerprint
                ),
                packageRoot: root
            )
            let after = try #require(try command.prepare())
            #expect(after.pages.isEmpty)
            #expect(after.withheld == nil)
            #expect(after.warnings.count == 1 && after.warnings[0].contains("PlayerModel.md"), "\(after.warnings)")
        }
    }

    @Test("when the evidence is gone, no page is called stale")
    func missingEvidence() throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { root in
            let command = try SwiftInferCommand.Docc.parse(["--directory", root.path])
            try command.run()
            try FileManager.default.removeItem(at: VerifyEvidenceStore.defaultPath(for: root))
            let plan = try #require(try command.prepare())
            #expect(plan.pages.isEmpty)
            #expect(!plan.warnings.contains { $0.contains(".md") }, "\(plan.warnings)")
        }
    }
}
