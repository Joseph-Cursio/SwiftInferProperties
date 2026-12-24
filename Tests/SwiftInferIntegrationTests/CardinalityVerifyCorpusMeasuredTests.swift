import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// Cycle 136 — the measured proof of the cycle-135 cardinality
/// gate-overrule. Over `Tests/Fixtures/cardinality-verify-corpus/` (three
/// real `@Reducer` reducers), runs `verify-interaction --all --family
/// cardinality` and asserts the three-way split the decision promised:
///
///   - **RouterFeature** — enforces the mutex, all Action cases payload-free
///     → FULL-coverage `measured-bothPass` → the Finding-G pin is OVERRULED
///     → discover promotes it `.possible → .verified` with the overrule
///     disclosure.
///   - **DrawerFeature** — enforces the mutex too (also `bothPass`), but its
///     Action carries a non-constructible `received(Data)` case → PARTIAL
///     coverage (`excludedActionCount == 1`) → the pin is NOT overruled →
///     stays `.possible`. The coverage gate, not the bothPass, decides.
///   - **InboxFeature** — BREAKS the mutex, in the one branch of a `Result`
///     payload no run ever sends. It passes with nothing excluded, so the
///     coverage gate has to count a partly tried action too → stays
///     `.possible`, and `docc` leaves it out.
///   - **LeakyFeature** — does NOT enforce the mutex (the cardinality false
///     positive) → `measured-defaultFails` → suppressed.
///
/// Spawns real `swift build`s resolving swift-composable-architecture;
/// tagged `.subprocess`.
@Suite("Cardinality verify corpus — gate-overrule measured proof (cycle 136)", .tags(.subprocess))
struct CardinalityVerifyCorpusMeasuredTests {

    @Test("full-coverage bothPass overrules the pin (→ Verified); partial stays Possible; false positive suppressed")
    func measuredOverruleSplitsThreeWays() async throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("cardinality-verify-corpus-measured")
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }

        let root = try CorpusPackager.package(
            moduleName: "CardinalityVerifyCorpus",
            fromSourcesDirectory: Self.fixtureDirectory,
            into: parent
        )

        let summary = try await VerifyInteractionSurvey.run(
            target: "CardinalityVerifyCorpus",
            familyFilter: "cardinality",
            workingDirectory: root,
            sequenceCount: 128
        )

        // Cycle 141 — widened to 5 reducers: + SheetRouterFeature
        // (Optional-presentation, mutex → full-coverage bothPass → Verified)
        // and PopoverFeature (3 Optional fields, no mutex → defaultFails).
        // InboxFeature (a `Result` whose `.success` is never sent) makes 6.
        #expect(summary.contains("Identities: 6 (--family cardinality)"))
        #expect(summary.contains("4 measured-bothPass"))
        #expect(summary.contains("2 measured-defaultFails"))
        // DrawerFeature discloses its excluded case (partial exploration);
        // the full-coverage reducers disclose nothing.
        #expect(summary.contains("explored 3 of 4 action types (excluded: received)"))
        #expect(summary.contains("explored 3 of 3 action types (partly tried: loaded (only .failure))"))

        // Evidence: 6 records; the coverage field distinguishes full vs
        // partial — the gate the overrule reads.
        let stored = VerifyEvidenceStore.load(startingFrom: root)
        #expect(stored.log.records.count == 6)
        #expect(stored.log.records.filter { $0.outcome == .measuredBothPass }.count == 4)
        #expect(stored.log.records.filter { $0.outcome == .measuredDefaultFails }.count == 2)
        let bothPass = stored.log.records.filter { $0.outcome == .measuredBothPass }
        // Full-coverage (0 excluded) bothPasses (Router, SheetRouter) and the
        // partial ones (Drawer excludes a case, Inbox tries one in part).
        #expect(bothPass.filter { $0.excludedActionCount == 0 }.count == 2)
        #expect(bothPass.filter { $0.excludedActionCount == 1 }.count == 2)

        // Payoff: discover folds the evidence through the cycle-135 overrule.
        let discovered = try SwiftInferCommand.DiscoverInteraction.runPipeline(
            target: "CardinalityVerifyCorpus",
            workingDirectory: root,
            includePossible: true
        )
        // Full-coverage bothPasses overrule the pin → Verified, with the
        // disclosure: RouterFeature (Bool indicator) + SheetRouterFeature
        // (Optional `!= nil` indicator).
        #expect(discovered.contains("(Verified)"))
        #expect(discovered.contains("isShowingSheet"))            // Router
        #expect(discovered.contains("state.activeSheet != nil"))  // SheetRouter
        #expect(discovered.contains("Finding-G pin overruled by full-coverage measured execution"))
        // DrawerFeature: partial bothPass → stays Possible (not promoted).
        #expect(discovered.contains("(Possible)"))
        #expect(discovered.contains("isShowingMenu"))
        // InboxFeature: every case was sent, one of them only as `.failure`.
        let inbox = discovered.components(separatedBy: "[Interaction-Invariant Suggestion]")
            .first { $0.contains("isShowingInbox") }
        #expect(inbox?.contains("(Possible)") == true)
        // The false positives are suppressed (their flags absent).
        #expect(!discovered.contains("isShowingBanner"))          // LeakyFeature
        #expect(!discovered.contains("activePopover"))            // PopoverFeature
    }

    /// `Tests/Fixtures/cardinality-verify-corpus/`, resolved against
    /// `#filePath` (this target can't see the CLI-test locator).
    static let fixtureDirectory: URL = {
        URL(fileURLWithPath: #filePath, isDirectory: false)
            .deletingLastPathComponent()  // SwiftInferIntegrationTests/
            .deletingLastPathComponent()  // Tests/
            .appendingPathComponent("Fixtures")
            .appendingPathComponent("cardinality-verify-corpus")
    }()
}
