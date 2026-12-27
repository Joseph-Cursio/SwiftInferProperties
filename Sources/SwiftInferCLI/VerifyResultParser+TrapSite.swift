import Foundation

/// A crash inside the edge pass, carried by `VerifyOutcome.edgePassTrapped`.
public struct EdgePassTrap: Equatable, Sendable {

    /// Where a totality stub was when the run crashed, read back from its `VERIFY_TRIAL_*` markers.
    public enum Site: Equatable, Sendable {
        /// Inside the call. `trial` and `input` are the ones that crashed.
        case calling(trial: Int, input: String)
        /// Building a trial's input. The function under test had not been called with it.
        case drawing(trial: Int)
        /// The stub prints no trial markers, as every law but `predicate` does.
        case unrecorded
    }

    public let site: Site
    /// The last stderr line that reads like the Swift runtime's account of the crash. The function
    /// under test may have logged it.
    public let runtimeMessage: String?

    public init(site: Site, runtimeMessage: String?) {
        self.site = site
        self.runtimeMessage = runtimeMessage
    }
}

/// Locating the trial a totality stub crashed in.
///
/// `StrategistDispatchEmitter.predicateBody` prints, for each trial, `VERIFY_TRIAL_DRAW` before it
/// builds the input, then `VERIFY_TRIAL_INPUT` and `VERIFY_TRIAL_INDEX` before the call. So the LAST
/// of these is what the run was doing when it crashed. Every earlier trial returned.
extension VerifyResultParser {

    /// Pass 1 completed and printed PASS, then the run died inside Pass 2. Because
    /// stdout is unbuffered in the stub, a marker that was printed survives the
    /// trap — so this is *not* an unevaluated law. Pass 1 returned a verdict over
    /// the ordinary domain, and the advisory boundary sweep is what crashed. It
    /// ran, so the outcome says so and names the input when the stub printed one.
    ///
    /// Reporting `.error` would discard a verdict the run actually produced.
    /// `x + 1` is the canonical case: monotone everywhere, traps at `Int.max`,
    /// which Pass 2 draws deliberately.
    static func verdictSurvivingTrappedEdgePass(
        defaultPass: Bool,
        edgePass: Bool,
        output: VerifierSubprocess.Output,
        lines: [String]
    ) -> VerifyOutcome? {
        guard defaultPass, !edgePass, trapReason(from: output) != nil else { return nil }
        // Both passes of a totality law print the same trial markers, so read only Pass 2's.
        let edgeLines = lines.drop { !$0.hasPrefix("VERIFY_DEFAULT_RESULT: PASS") }
        return .edgePassTrapped(
            defaultTrials: Int(value(forMarker: "VERIFY_DEFAULT_TRIALS:", in: lines) ?? "") ?? 0,
            trap: EdgePassTrap(site: trapSite(in: Array(edgeLines)), runtimeMessage: runtimeMessage(from: output))
        )
    }

    static func trapSite(in lines: [String]) -> EdgePassTrap.Site {
        let drawMarker = "VERIFY_TRIAL_DRAW:"
        let inputMarker = "VERIFY_TRIAL_INPUT:"
        let inputStart = lines.lastIndex { $0.hasPrefix(inputMarker) }
        if let drawStart = lines.lastIndex(where: { $0.hasPrefix(drawMarker) }), drawStart > inputStart ?? -1 {
            return .drawing(trial: trialNumber(drawMarker, in: lines))
        }
        guard let inputStart, let input = printedValue(forMarker: inputMarker, in: Array(lines[inputStart...])) else {
            return .unrecorded
        }
        return .calling(trial: trialNumber("VERIFY_TRIAL_INDEX:", in: lines), input: input)
    }

    /// The number on the last `marker` line, or -1 when there is none.
    private static func trialNumber(_ marker: String, in lines: [String]) -> Int {
        lines.last { $0.hasPrefix(marker) }
            .flatMap { value(forMarker: marker, in: [$0]) }
            .flatMap { Int($0) } ?? -1
    }

    /// The last stderr line that reads like the runtime's account of a crash, or `nil`. The last,
    /// because the crash comes after anything the subject logged.
    static func runtimeMessage(from output: VerifierSubprocess.Output) -> String? {
        output.stderr
            .split(separator: "\n")
            .last { line in runtimeFailureMarkers.contains { line.contains($0) } }
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
