/// Reading `MARKER: value` lines out of a verifier's stdout.
extension VerifyResultParser {

    /// The two values an operand law was refuted on, each as `String(reflecting:)` printed it.
    ///
    /// Apart from `DefaultFailDetail.input`, which shows both on one line for a reader
    /// (`3 | operand: 5`): that text cannot be taken apart again when a value contains the separator,
    /// and `"\(value)"` drops a string's quotes.
    static func operandValues(in lines: [String]) -> OperandValues? {
        guard let value = printedValue(forMarker: "VERIFY_DEFAULT_VALUE_SOURCE:", in: lines),
              let operand = printedValue(forMarker: "VERIFY_DEFAULT_OPERAND_SOURCE:", in: lines) else { return nil }
        return OperandValues(value: value, operand: operand)
    }

    /// Stdout's lines, blank ones included, because a printed value may hold them.
    ///
    /// Split on the newline SCALAR. `"\r\n"` is one `Character`, so splitting characters joins a
    /// value that ends in a carriage return to the marker after it.
    static func markerLines(_ stdout: String) -> [String] {
        var lines = stdout.unicodeScalars
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0) }
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    /// Extract the value following a `MARKER:` prefix on the first
    /// matching line. V1.151 — strips only the single separator space the
    /// stub prints after the marker's colon (`print("MARKER: \(value)")`),
    /// *preserving the value's own leading/trailing whitespace* so a
    /// whitespace-significant counterexample (e.g. `"  -"` for an
    /// indentation function) survives faithfully into the rendered output
    /// and the emitted regression test, instead of collapsing to `"-"`.
    ///
    /// One line. For a value of the subject's, which may span several, see `printedValue`.
    static func value(forMarker marker: String, in lines: [String]) -> String? {
        lines.first { $0.hasPrefix(marker) }.map { textAfter(marker, in: $0) }
    }

    /// The value printed after `marker`, up to the next marker or the end of the output.
    ///
    /// Only for a marker that the stub follows with another marker or with `exit`. After any other,
    /// the subject may run again, and what it prints would be read as part of the value.
    static func printedValue(forMarker marker: String, in lines: [String]) -> String? {
        guard let start = lines.firstIndex(where: { $0.hasPrefix(marker) }) else { return nil }
        let rest = lines[(start + 1)...].prefix { !$0.hasPrefix("VERIFY_") }
        return ([textAfter(marker, in: lines[start])] + rest).joined(separator: "\n")
    }

    private static func textAfter(_ marker: String, in line: String) -> String {
        let value = line.dropFirst(marker.count)
        return String(value.first == " " ? value.dropFirst() : value)
    }
}
