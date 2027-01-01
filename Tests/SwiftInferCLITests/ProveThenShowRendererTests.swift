import Foundation
@testable import SwiftInferCLI
import Testing

/// V1.144 — the prove-then-show classifier/renderer. Groups live survey
/// records into Proven / Disproven / Unverifiable / Inconclusive, with the
/// unverifiable remainder explicitly separated from a pass.
@Suite("ProveThenShowRenderer — V1.144 test-then-surface view")
struct ProveThenShowRendererTests {

    private typealias Record = SwiftInferCommand.Verify.SurveyRecord
    private typealias Outcome = SwiftInferCommand.Verify.SurveyOutcome

    private func record(
        _ carrier: String?,
        _ template: String,
        _ function: String,
        _ outcome: Outcome,
        detail: String? = nil,
        counterexample: String? = nil
    ) -> Record {
        Record(
            identityHash: "0x\(function)\(template)",
            templateName: template,
            primaryFunctionName: function,
            carrier: carrier,
            outcome: outcome,
            outcomeDetail: detail,
            counterexample: counterexample
        )
    }

    /// The index can hold other targets' suggestions, so it isn't said to be empty.
    @Test("V1.144 — nothing to test → says that the target has none")
    func emptyRecords() {
        #expect(ProveThenShowRenderer.render([]).hasPrefix("No picks to verify — the target has no suggestion"))
    }

    @Test("the first line counts the rules a run answered, not those that never ran or ended in an error")
    func firstLineCountsAnswers() {
        let outcomes: [(Outcome, Int)] = [
            (.measuredBothPass, 1), (.measuredDefaultFails, 1), (.measuredEdgeCaseAdvisory, 1),
            (.architecturalCoveragePending, 0), (.measuredError, 0),
        ]
        for (outcome, tested) in outcomes {
            let out = ProveThenShowRenderer.render([record("Level", "commutativity", "join(_:_:)", outcome)])
            #expect(out.hasPrefix("Prove-then-show — \(tested) of 1 pick(s) tested\n"), "\(outcome): \(out)")
        }
    }

    @Test("a counterexample on several lines stays in its row")
    func multilineCounterexample() {
        for tier in [nil, "Strong"] as [String?] {
            let row = Record(
                identityHash: "0x1", templateName: "commutativity", primaryFunctionName: "merge(_:)",
                carrier: "Note", outcome: .measuredDefaultFails, outcomeDetail: nil, tier: tier, counterexample: "a\nb"
            )
            let rendered = ProveThenShowRenderer.render([row])
            #expect(rendered.contains(#"[counterexample: "a\nb"]"#), "\(rendered)")
        }
    }

    @Test("V1.144 — the buckets classify by outcome, with a summary tally")
    func fourBuckets() {
        let disproven = record(
            "Level", "commutativity", "combine(_:_:)", .measuredDefaultFails,
            counterexample: "combine(low, high)"
        )
        let unverifiable = record(
            "BigUInt", "commutativity", "+(a:b:)", .architecturalCoveragePending,
            detail: "unsupported-carrier: BigUInt"
        )
        let records: [Record] = [
            record("Level", "commutativity", "join(_:_:)", .measuredBothPass),
            record("Level", "associativity", "join(_:_:)", .measuredBothPass),
            disproven,
            unverifiable,
            record("Flaky", "idempotence", "wobble()", .measuredError, detail: "build-failed"),
        ]
        let out = ProveThenShowRenderer.render(records)
        #expect(out.contains("Prove-then-show — 3 of 5 pick(s) tested"))
        // Expected-to-hold is 0 here: these rows carry no tier, and an untiered
        // refutation stays in DISPROVEN rather than being promoted on missing
        // information.
        #expect(out.contains(
            "Proven 2 · Expected-to-hold 0 · Disproven 1 · Unverifiable 1 · Inconclusive 1"
        ))
        // Section headers present.
        #expect(out.contains("PROVEN — surface these"))
        #expect(out.contains("DISPROVEN — a low-confidence guess"))
        #expect(out.contains("UNVERIFIABLE — NOT tested, NOT a pass"))
        #expect(out.contains("INCONCLUSIVE"))
        // Rows land in the right sections.
        #expect(out.contains("✓ Level  commutativity  join(_:_:)"))
        #expect(out.contains("✗ Level  commutativity  combine(_:_:)   [counterexample: combine(low, high)]"))
        #expect(out.contains("? BigUInt  commutativity  +(a:b:)   (unsupported-carrier: BigUInt)"))
    }

    @Test("V1.144 — empty sections are omitted entirely")
    func emptySectionsOmitted() {
        // Only proven rows → no Disproven/Unverifiable/Inconclusive headers.
        let out = ProveThenShowRenderer.render([
            record("Level", "commutativity", "join(_:_:)", .measuredBothPass)
        ])
        #expect(out.contains("PROVEN"))
        #expect(!out.contains("DISPROVEN"))
        #expect(!out.contains("UNVERIFIABLE"))
        #expect(!out.contains("INCONCLUSIVE"))
    }

    @Test("V1.144 — shrunk counterexample preferred over the raw one")
    func shrunkPreferred() {
        let rec = Record(
            identityHash: "0x1", templateName: "commutativity", primaryFunctionName: "f(_:_:)",
            carrier: "T", outcome: .measuredDefaultFails,
            outcomeDetail: nil, counterexample: "big", shrunkCounterexample: "min"
        )
        let out = ProveThenShowRenderer.render([rec])
        #expect(out.contains("[counterexample: min]"))
        #expect(!out.contains("[counterexample: big]"))
    }

    @Test("V1.144 — free functions (nil carrier) render as (free)")
    func freeFunctionCarrier() {
        let out = ProveThenShowRenderer.render([
            record(nil, "monotonicity", "log(_:)", .measuredBothPass)
        ])
        #expect(out.contains("✓ (free)  monotonicity  log(_:)"))
    }
}
