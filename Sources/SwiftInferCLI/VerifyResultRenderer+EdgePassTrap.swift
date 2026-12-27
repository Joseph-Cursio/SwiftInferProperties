extension VerifyResultRenderer {

    /// The first pass held and the second one crashed. The crash is a warning beside the verdict:
    /// `docs/design/verify-edge-pass.md` has why it doesn't change it.
    static func renderEdgePassTrapped(defaultTrials: Int, trap: EdgePassTrap, context: Context) -> String {
        let subject = renderShape(for: context).subjectLine(context: context)
        var lines = [
            "⚠ verify holds for ordinary values; the edge pass crashed: \(subject),",
            "    default pass \(defaultTrials)/\(defaultTrials), then on boundary values:",
        ]
        switch trap.site {
        case let .calling(trial, input):
            lines.append("    crashed at trial \(trial) on input \(displayValue(input))")

        case let .drawing(trial):
            lines.append("    crashed while building the input for trial \(trial), before the call")

        case .unrecorded:
            lines.append("    crashed; this law's check doesn't record which input it was")
        }
        if let message = trap.runtimeMessage {
            lines.append("    stderr: \(message)")
        }
        return lines.joined(separator: "\n")
    }
}
