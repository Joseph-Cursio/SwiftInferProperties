import ArgumentParser
import Foundation
import SwiftInferCore

/// V1.143.B — pure, testable replay outcome. Hoisted to file scope (the
/// `nesting` lint rule caps at one level and `Verify` is already nested in
/// `SwiftInferCommand`).
struct ReplayReport {

    enum Status: String {
        case stillFailing
        case nowHolds
        case inconclusive
        case skipped
    }

    struct Line {
        let identityHash: String
        let template: String
        let status: Status
        let detail: String?
        /// The target whose code was run. Each target that states the law has a line.
        var target: String?
    }

    let lines: [Line]

    /// Map a re-verify outcome to a replay status. A recorded counterexample
    /// that still fails is a present bug; a now-passing one means the property
    /// was fixed (the corpus entry is holding); error / coverage-pending are
    /// inconclusive (the run couldn't render a verdict), and fail the gate too.
    static func status(for outcome: SwiftInferCommand.Verify.SurveyOutcome) -> Status {
        switch outcome {
        case .measuredDefaultFails: return .stillFailing
        case .measuredBothPass, .measuredEdgeCaseAdvisory: return .nowHolds
        case .measuredError, .architecturalCoveragePending: return .inconclusive
        }
    }

    func count(_ status: Status) -> Int { lines.filter { $0.status == status }.count }

    /// The CI gate: red while any recorded counterexample still fails, or could not be run. Until
    /// #880 the second kind left it green, so code that no longer compiled passed the check.
    /// A skipped one doesn't count: the law is gone from the index, so there is nothing to run.
    var failsGate: Bool { count(.stillFailing) + count(.inconclusive) > 0 }

    func render() -> String {
        let copies = Dictionary(grouping: lines, by: \.identityHash)
        var out = [
            "verify --replay-only: \(copies.count) recorded counterexample(s)",
            "  ✓ now holds: \(count(.nowHolds))   ✗ still failing: \(count(.stillFailing))"
                + "   ? inconclusive: \(count(.inconclusive))   – skipped: \(count(.skipped))",
        ]
        if count(.inconclusive) > 0 {
            out.append("  An inconclusive one fails the check: it could not be run, so nothing shows that it is fixed.")
        }
        let stale = lines.filter { UnverifiableCause.classify(detail: $0.detail) == .staleIndexEntry }
        if !stale.isEmpty {
            out.append("  The index is older than this swift-infer. Run this, then the check again:")
            for target in Set(stale.map { $0.target ?? "<X>" }).sorted() {
                out.append("    swift-infer index --target \(target)")
            }
        }
        for line in lines.sorted(by: { $0.identityHash < $1.identityHash }) {
            let suffix = line.detail.map { " — \($0)" } ?? ""
            let isAlone = copies[line.identityHash]?.count == 1
            let target = isAlone ? "" : line.target.map { " (\($0))" } ?? ""
            out.append("    \(Self.glyph(line.status)) \(line.identityHash) [\(line.template)]\(target)\(suffix)")
        }
        return out.joined(separator: "\n")
    }

    private static func glyph(_ status: Status) -> String {
        switch status {
        case .stillFailing: return "✗"
        case .nowHolds: return "✓"
        case .inconclusive: return "?"
        case .skipped: return "–"
        }
    }
}

extension SwiftInferCommand.Verify {

    /// V1.143.B — corpus-first replay (regression gate). Re-verifies every
    /// suggestion that has a recorded counterexample in
    /// `.swiftinfer/verify-corpus.json` and classifies each: still-failing,
    /// now-holding, inconclusive, or skipped (no longer in the index). Because
    /// the verify seed is deterministic from the identity hash, re-verifying an
    /// identity reproduces its recorded counterexample when the property is
    /// still broken, or passes once it's fixed. Exits non-zero if any recorded
    /// counterexample still fails or can't be run — a CI guard that stays red until
    /// the known bugs are fixed, then green forever (catching any later regression).
    static func runReplayOnly(
        indexPathOverride: String?,
        budgetString: String,
        workingDirectory: URL
    ) throws {
        let packageRoot = findPackageRoot(startingFrom: workingDirectory) ?? workingDirectory
        let corpus = VerifyCorpusStore.load(packageRoot: packageRoot).corpus
        guard corpus.entries.isEmpty == false else {
            print(
                "verify --replay-only: no recorded counterexamples in "
                    + VerifyCorpusStore.conventionalRelativePath
            )
            return
        }
        let corpusIdentities = Set(corpus.entries.map(\.identityHash))
        let index = try loadIndex(indexPathOverride: indexPathOverride, packageRoot: packageRoot)
        let config = SurveyConfig(
            budget: parseBudget(budgetString),
            corpusModuleName: nil,
            corpusProductName: nil,
            emitRegression: false,
            allShapes: index.typeShapes,
            sourceFileByTypeName: index.sourceFileByTypeName
        )

        var lines: [ReplayReport.Line] = []
        var matched: Set<String> = []
        for indexed in index.entries {
            let entry = replayable(indexed)
            let normalized = VerifyEvidenceRecorder.normalizedIdentityHash(entry.identityHash)
            guard corpusIdentities.contains(normalized) else { continue }
            matched.insert(normalized)
            let record = surveyRecord(for: entry, packageRoot: packageRoot, config: config)
            lines.append(
                ReplayReport.Line(
                    identityHash: normalized,
                    template: entry.templateName,
                    status: ReplayReport.status(for: record.outcome),
                    detail: record.outcomeDetail,
                    target: entry.target
                )
            )
        }
        // Recorded identities with no current index entry — can't re-verify.
        for skipped in corpusIdentities.subtracting(matched).sorted() {
            lines.append(
                ReplayReport.Line(
                    identityHash: skipped,
                    template: corpus.entries(for: skipped).first?.template ?? "(unknown)",
                    status: .skipped,
                    detail: "no current index entry"
                )
            )
        }
        let report = ReplayReport(lines: lines)
        print(report.render())
        if report.failsGate { throw ExitCode.failure }
    }

    /// A row that a survey would leave out (`StructuralBlocker`) is run here, as it has been once:
    /// `verify --suggestion` found its counterexample.
    static func replayable(_ entry: SemanticIndexEntry) -> SemanticIndexEntry {
        var entry = entry
        entry.structuralBlocker = nil
        return entry
    }
}
