import SwiftInferCore

/// V1.149 — `swift-infer report`: a read-only, one-glance overview of what the
/// tool knows about a project, folding the SemanticIndex (algebraic +
/// interaction), the measured-verify evidence, and the cross-type insights
/// into a single status view. Pure; the command does the loading.
enum ReportRenderer {

    // Derived from `Tier` (order + labels) so the breakdown can't drift from the enum.
    private static let tierOrder = Tier.reportDisplayOrder.map(\.label)

    static func render(
        index: IndexStore.Index,
        evidence: VerifyEvidenceLog,
        insights: [InsightsGroup]
    ) -> String {
        var lines = ["SwiftInfer report  (index updated \(index.updatedAt))", ""]
        lines += algebraicSection(index.entries)
        lines += interactionSection(index.interactionEntries)
        lines += verifySection(evidence, index: index)
        lines += insightsSection(insights)
        lines.append("Detail: `swift-infer query` · `insights` · `prove-then-show`")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Sections

    private static func algebraicSection(_ entries: [SemanticIndexEntry]) -> [String] {
        guard !entries.isEmpty else { return ["Algebraic surface — none indexed", ""] }
        return [
            "Algebraic surface — \(entries.count) propert\(entries.count == 1 ? "y" : "ies")",
            "  " + tierBreakdown(entries.map(\.tier)),
            "  by template: " + countBreakdown(entries.map(\.templateName)),
            "",
        ]
    }

    private static func interactionSection(_ entries: [InteractionIndexEntry]) -> [String] {
        guard !entries.isEmpty else { return ["Interaction surface — none indexed", ""] }
        return [
            "Interaction surface — \(entries.count) invariant(s)",
            "  " + tierBreakdown(entries.map(\.tier)),
            "  by family: " + countBreakdown(entries.map(\.family)),
            "",
        ]
    }

    private static func verifySection(_ evidence: VerifyEvidenceLog, index: IndexStore.Index) -> [String] {
        guard !evidence.records.isEmpty else {
            return ["Measured verify — no evidence yet (run `swift-infer verify --all-from-index`)", ""]
        }
        func count(_ outcome: VerifyEvidenceOutcome) -> Int {
            evidence.records.filter { $0.outcome == outcome }.count
        }
        let inconclusive = count(.measuredEdgeCaseAdvisory) + count(.measuredError)
        let partial = evidence.passes(in: index).partial
        let partialTally = partial.isEmpty ? "" : " (\(partial.count) partial)"
        var lines = [
            "Measured verify — \(evidence.records.count) record(s)",
            "  Proven \(count(.measuredBothPass))\(partialTally) · Disproven \(count(.measuredDefaultFails)) "
                + "· Unverifiable \(count(.architecturalCoveragePending)) · Inconclusive \(inconclusive)",
        ]
        if !partial.isEmpty {
            lines.append("  Partial — passed, but some actions were not fully tried:")
            lines += partial
                .sorted { $0.template < $1.template }
                .map { "    ~ \($0.template)  \($0.identityHash)  — \($0.partialPassNote)" }
        }
        // **Named, not counted.** `Disproven 1` was the only trace a measured refutation left
        // anywhere on a default surface, and one digit is not a finding: learning WHICH law
        // failed meant reading `.swiftinfer/verify-evidence.json` by hand. A refutation is the
        // strongest evidence this tool holds, so it is the last thing that should need a
        // JSON reader. Listed before the Unverifiable breakdown because it is a result and
        // that is a gap.
        let disproven = evidence.records.filter { $0.outcome == .measuredDefaultFails }
        if !disproven.isEmpty {
            lines.append("  Disproven — executed and refuted:")
            lines += disproven
                .sorted { $0.template < $1.template }
                .map { record in
                    "    ✗ \(record.template)  \(record.identityHash)"
                        + "  \(record.detail.map { "— \($0)" } ?? "")"
                }
        }
        lines += GenHookHint.lines(
            details: evidence.records
                .filter { $0.outcome == .architecturalCoveragePending }
                .map(\.detail),
            indent: "  "
        )
        lines.append("")
        return lines
    }

    private static func insightsSection(_ groups: [InsightsGroup]) -> [String] {
        guard !groups.isEmpty else {
            return ["Cross-type structure — none (need ≥2 types sharing a Strong/Likely shape)", ""]
        }
        var lines = ["Cross-type structure — \(groups.count) group(s)"]
        for group in groups {
            let members = group.members.map(\.typeName).joined(separator: ", ")
            lines.append("  ▸ \(group.members.count) types share a \(group.structure) shape (\(members))")
        }
        lines.append("")
        return lines
    }

    // MARK: - Helpers

    private static func tierBreakdown(_ tiers: [String]) -> String {
        var counts: [String: Int] = [:]
        for tier in tiers { counts[tier, default: 0] += 1 }
        let parts = tierOrder.compactMap { tier -> String? in
            let count = counts[tier] ?? 0
            return count == 0 ? nil : "\(tier) \(count)"
        }
        return parts.isEmpty ? "(no tiers)" : parts.joined(separator: " · ")
    }

    private static func countBreakdown(_ names: [String], limit: Int = 8) -> String {
        var counts: [String: Int] = [:]
        for name in names { counts[name, default: 0] += 1 }
        let ordered = counts.sorted(by: CountOrdering.byCountDescendingThenName)
        let shown = ordered.prefix(limit).map { "\($0.key) \($0.value)" }
        let extra = ordered.count > limit ? ", +\(ordered.count - limit) more" : ""
        return shown.joined(separator: ", ") + extra
    }
}
