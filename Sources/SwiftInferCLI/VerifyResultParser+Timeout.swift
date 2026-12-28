/// A run that reached its time limit after the default pass had held, carried by
/// `VerifyOutcome.edgePassTimedOut`. It may have been in an endless loop, or only slow.
public struct EdgePassTimeout: Equatable, Sendable {

    /// What the run was doing when it was stopped.
    public enum Site: Equatable, Sendable {
        /// The edge pass. The trial is the one it was on, not always one that would never end.
        case edgePass(EdgePassTrap.Site)
        /// A companion law, which runs before the edge pass, so that never started.
        case companionLaw(String)
    }

    public let site: Site
    /// The limit for the whole run, in seconds.
    public let limit: Int

    public init(site: Site, limit: Int) {
        self.site = site
        self.limit = limit
    }
}

/// Reading a run that `VerifierSubprocess` stopped at its time limit.
extension VerifyResultParser {

    /// Whether a stopped run had already printed a verdict on the primary law: a counterexample, or
    /// the default pass's PASS. `VerifierSubprocess.runVerifierBinary` throws for any other.
    static func hasVerdict(_ output: VerifierSubprocess.Output) -> Bool {
        if case .error = parse(output) { return false }
        return true
    }

    /// The default pass printed PASS, then the run was stopped before the edge pass had a result.
    /// The verdict stands, as it does when the edge pass crashes (`verdictSurvivingTrappedEdgePass`).
    static func verdictOutlastingTheLimit(
        _ output: VerifierSubprocess.Output, lines: [String]
    ) -> VerifyOutcome? {
        // Both passes of a totality law print the same trial markers, so read only what follows Pass 1.
        let later = lines.drop { !$0.hasPrefix("VERIFY_DEFAULT_RESULT: PASS") }
        guard let limit = output.timedOutAfter, !later.isEmpty else { return nil }
        let unfinishedLaw = later.contains(companionLawsEnd)
            ? nil
            : companionLawNames.last { later.contains("VERIFY_DEFAULT_LAW_\($0)_BEGIN") }
        return .edgePassTimedOut(
            defaultTrials: Int(value(forMarker: "VERIFY_DEFAULT_TRIALS:", in: lines) ?? "") ?? 0,
            timeout: EdgePassTimeout(
                site: unfinishedLaw.map { .companionLaw($0) } ?? .edgePass(trapSite(in: Array(later))),
                limit: limit
            )
        )
    }
}
