/// Prompt rendering + input parsing for the `[A/B/B'/s/n/?]` triage
/// loop. Extracted from the main `InteractiveTriage` body to keep the
/// orchestrator under SwiftLint's 250-line type-body cap after
/// M8.4.b.1's `B'` arm landed.
extension InteractiveTriage {

    /// Compose the prompt line. M6.4 ships `[A/s/n/?]`; M7.5b extends
    /// to `[A/B/s/n/?]` when a primary proposal is attached; M8.4.b.1
    /// further extends to `[A/B/B'/s/n/?]` when a secondary proposal
    /// is also attached (incomparable arms or the SetAlgebra
    /// secondary). `protocols` names what `B` and `B'` would declare the
    /// type to conform to, in the order of the proposals list — position 0
    /// is primary, position 1 is secondary. It is the only place, before the
    /// answer, that says which protocol it is.
    static func promptLine(position: Int, total: Int, protocols: [String] = []) -> String {
        let conformances = zip(["B", "B'"], protocols).map { "\($0) (\($1))" }
        let arms = ["Accept (A)"] + conformances + ["Skip (s)", "Reject (n)", "Help (?)"]
        return "[\(position)/\(total)] \(arms.joined(separator: " / "))"
    }

    enum Choice {
        case accept, conformance, conformancePrime, skip, reject
    }

    /// Read one valid choice from `prompt`, looping on `?` (help) and
    /// invalid input. Returns `.skip` on EOF as a safe default —
    /// piped input running out shouldn't auto-accept anything. `b` is
    /// only recognized when `protocols` has a first one; `b'` and `c`
    /// (typing-friendly alias) are only recognized when it has a second.
    /// Unrecognized input falls through (so users don't accidentally
    /// trigger a non-existent conformance write). `generatedFolder` is
    /// where the help says that files go.
    static func readChoice(
        prompt: any PromptInput,
        output: any DiscoverOutput,
        generatedFolder: String,
        protocols: [String] = []
    ) -> Choice {
        while true {
            output.write("> ")
            guard let line = prompt.readLine() else { return .skip }
            let trimmed = line.trimmingCharacters(in: .whitespaces).lowercased()
            switch trimmed {
            case "a": return .accept
            case "b" where !protocols.isEmpty: return .conformance

            // M8.4.b.1 — `b'` matches the rendered prompt notation
            // verbatim; `c` is a typing-friendly alias since some
            // terminals/keyboards make the apostrophe awkward.
            case "b'" where protocols.count >= 2: return .conformancePrime
            case "c" where protocols.count >= 2: return .conformancePrime
            case "s", "": return .skip // empty line = skip-for-now (default-on-Enter)
            case "n": return .reject

            case "?", "h", "help":
                output.write(helpText(generatedFolder: generatedFolder, protocols: protocols))

            default:
                output.write("Unrecognized input '\(trimmed)'. Type ? for help.")
            }
        }
    }

    static func helpText(generatedFolder: String, protocols: [String] = []) -> String {
        var text = """
            A — accept this suggestion. For idempotence / round-trip /
                monotonicity / invariant-preservation / commutativity /
                associativity / identity-element / inverse-pair, a
                property-test stub is written to
                \(generatedFolder)/SwiftInfer/<TemplateName>/<Suite>.swift, where
                <Suite> is the type, function and template in UpperCamelCase
                with Tests after them — the name of the suite it declares.
            """
        if let primary = protocols.first {
            text += "\n"
            text += """
                B — accept Option B (RefactorBridge conformance to \(primary)).
                    A conformance extension is written to
                    \(generatedFolder)/SwiftInferRefactors/<TypeName>/\(primary).swift.
                    Once chosen for a type, subsequent suggestions on
                    that type collapse to [A/s/n/?].
                """
        }
        if protocols.count >= 2 {
            text += "\n"
            text += """
                B' — accept the secondary RefactorBridge conformance,
                    to \(protocols[1]). Type `b'` or `c` (alias). Same
                    writeout shape as B; once chosen for a type,
                    subsequent suggestions on that type collapse to
                    [A/s/n/?].
                """
        }
        text += "\n"
        text += """
            s — skip for now. Re-surfaces in future --interactive runs.
                (Also the default if you press Enter.)
            n — reject. Hides this suggestion from future runs.
            ? — show this help.
            """
        return text
    }
}
