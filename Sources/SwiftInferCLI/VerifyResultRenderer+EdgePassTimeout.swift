extension VerifyResultRenderer {

    /// The first pass held and the run reached its time limit in the second one. Nothing here says
    /// the function hangs, because a slow run ends the same way.
    static func renderEdgePassTimedOut(defaultTrials: Int, timeout: EdgePassTimeout, context: Context) -> String {
        let subject = renderShape(for: context).subjectLine(context: context)
        let held = "    default pass \(defaultTrials)/\(defaultTrials)"
        let stopped = "stopped after \(timeout.limit) s, the limit for the whole run"
        var lines: [String]
        switch timeout.site {
        case let .companionLaw(law):
            lines = [
                "⚠ verify holds for ordinary values; the edge pass was not reached: \(subject),",
                "\(held), then companion law \(law):",
                "    \(stopped), before \(law) was done; boundary values were not tried",
            ]

        case let .edgePass(site):
            lines = [
                "⚠ verify holds for ordinary values; the edge pass didn't finish: \(subject),",
                "\(held), then on boundary values:",
            ]
            switch site {
            case let .calling(trial, input):
                lines.append("    \(stopped), at trial \(trial) on input \(displayValue(input))")

            case let .drawing(trial):
                lines.append("    \(stopped), while building the input for trial \(trial)")

            case .unrecorded:
                lines.append("    \(stopped); this law's check doesn't record which input it was on")
            }
        }
        lines.append("    either a call never returns, or the run is only slow")
        return lines.joined(separator: "\n")
    }
}
