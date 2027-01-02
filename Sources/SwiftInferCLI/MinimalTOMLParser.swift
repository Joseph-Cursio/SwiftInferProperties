import Foundation

/// One value in the parsed TOML map. M2.2 only needs booleans and
/// strings; numbers / dates / arrays land in subsequent milestones if
/// the config surface ever requires them (and likely as a dep swap, see
/// `MinimalTOMLParser`'s doc comment).
public enum TOMLValue: Sendable, Equatable {
    case boolean(Bool)
    case string(String)
}

/// Thrown by `MinimalTOMLParser.parse` when the input violates the
/// supported subset. `line` is 1-based to match how editors display it
/// — `ConfigLoader` includes it in the warning rendered to stderr.
public struct TOMLParseError: Error, Equatable, CustomStringConvertible {

    public let line: Int
    public let message: String

    public init(line: Int, message: String) {
        self.line = line
        self.message = message
    }

    public var description: String {
        "TOML parse error at line \(line): \(message)"
    }
}

/// Hand-rolled TOML 1.0 subset sufficient for `.swiftinfer/config.toml`
/// in M2.2: section headers, key-value pairs whose values are booleans
/// or basic double-quoted strings, line-trailing comments. The M2 plan
/// (open decision #1) defaults to hand-parsing rather than adding a
/// TOML dep — config keys for M2 + M3 + M4 are projected to stay under
/// ten total. If the config surface grows past that, swap to a full
/// TOML library and delete this file.
///
/// **Supported.**
///
/// ```toml
/// # comments survive only outside strings
///
/// [discover]                       # section header
/// includePossible = true           # boolean
/// vocabularyPath = "vocab.json"    # string with \\ \" \n \t escapes
/// ```
///
/// **Explicitly unsupported (reported on encounter).** Numbers, dates,
/// arrays, inline tables, dotted keys, multi-line strings, literal
/// strings, sub-tables. Any of these mean the input outgrew the M2
/// plan's assumption — surfacing as a parse error keeps the tool
/// honest about what it actually understands.
///
/// **One bad entry, or a file that can't be followed.** An entry whose key
/// or value isn't supported goes to the caller, which may go on without it
/// (#847). A section header that can't be read, or a line that is neither a
/// header nor an entry, always throws: what comes after it can't be placed.
public enum MinimalTOMLParser {

    /// Parse a TOML subset. Returns `[section: [key: value]]` where the
    /// root section (keys outside any `[header]`) is keyed by `""`.
    /// Sections are only created in the result when they hold at least
    /// one key, so an empty file decodes to an empty dictionary.
    ///
    /// `onBadEntry` gets each `key = value` that can't be read, which is then left out, with the lines
    /// its value runs over. By default it is thrown.
    public static func parse(
        _ text: String,
        onBadEntry: (TOMLParseError) throws -> Void = { throw $0 }
    ) throws -> [String: [String: TOMLValue]] {
        var sections: [String: [String: TOMLValue]] = [:]
        var openedHeaderSections: Set<String> = []
        var currentSection = ""
        var lastLineOfBadEntry = -1

        let lines = text.components(separatedBy: "\n")
        for (idx, rawLine) in lines.enumerated() where idx > lastLineOfBadEntry {
            let lineNumber = idx + 1
            let withoutComment = stripComment(from: rawLine)
            let trimmed = withoutComment.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            if trimmed.hasPrefix("[") {
                currentSection = try parseSectionHeader(
                    trimmed,
                    lineNumber: lineNumber,
                    openedSoFar: &openedHeaderSections
                )
                continue
            }
            guard let equalsIdx = trimmed.firstIndex(of: "=") else {
                throw TOMLParseError(
                    line: lineNumber,
                    message: "expected key-value or section header, got: \(trimmed)"
                )
            }
            let key = trimmed[..<equalsIdx].trimmingCharacters(in: .whitespaces)
            let value = trimmed[trimmed.index(after: equalsIdx)...].trimmingCharacters(in: .whitespaces)
            do {
                try parseEntry(
                    key, value, into: &sections, section: currentSection, lineNumber: lineNumber
                )
            } catch let error as TOMLParseError {
                try onBadEntry(error)
                lastLineOfBadEntry = try lastLineOfValue(at: idx, in: lines)
            }
        }
        return sections
    }

    /// The index of the last line of the value on line `index`. An array, an inline table, or a string in
    /// three quotes can run over several.
    private static func lastLineOfValue(at index: Int, in lines: [String]) throws -> Int {
        var depth = 0
        var openQuotes: String?
        for line in lines.indices.dropFirst(index) {
            var rest = lines[line][...]
            if line == index { rest = rest.drop { $0 != "=" }.dropFirst().drop(while: \.isWhitespace) }
            while !rest.isEmpty {
                depth += skipNext(in: &rest, openQuotes: &openQuotes)
                if openQuotes == nil, depth <= 0 { return line }
            }
            // Only three quotes hold a string open past the end of its line.
            if openQuotes?.count == 1 { openQuotes = nil }
            if openQuotes == nil, depth <= 0 { return line }
        }
        throw TOMLParseError(line: index + 1, message: "the value that starts here has no end")
    }

    /// Skips quotes, a comment or one character. Returns 1 for an opening bracket or brace, -1 for a closing
    /// one, and 0 for the rest, such as one inside a string.
    private static func skipNext(in rest: inout Substring, openQuotes: inout String?) -> Int {
        if let quotes = openQuotes {
            // Of more than three quotes in a row, the last three close the string.
            if rest.hasPrefix(quotes), !rest.dropFirst().hasPrefix(quotes) {
                openQuotes = nil
                rest = rest.dropFirst(quotes.count)
            } else {
                rest = rest.dropFirst(rest.first == "\\" && quotes.hasPrefix("\"") ? 2 : 1)
            }
            return 0
        }
        openQuotes = ["\"\"\"", "'''", "\"", "'"].first(where: rest.hasPrefix)
        let char = rest.first
        rest = char == "#" ? "" : rest.dropFirst(openQuotes?.count ?? 1)
        if char == "[" || char == "{" { return 1 }
        return char == "]" || char == "}" ? -1 : 0
    }

    // MARK: - Section + key-value lines

    private static func parseSectionHeader(
        _ line: String,
        lineNumber: Int,
        openedSoFar: inout Set<String>
    ) throws -> String {
        guard line.hasSuffix("]") else {
            throw TOMLParseError(line: lineNumber, message: "expected closing ']' for section header")
        }
        let inner = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        guard !inner.isEmpty else {
            throw TOMLParseError(line: lineNumber, message: "section name cannot be empty")
        }
        guard isValidBareKey(inner) else {
            throw TOMLParseError(
                line: lineNumber,
                message: "section name '\(inner)' contains characters outside [A-Za-z0-9_-]"
            )
        }
        if openedSoFar.contains(inner) {
            throw TOMLParseError(line: lineNumber, message: "duplicate section header [\(inner)]")
        }
        openedSoFar.insert(inner)
        return inner
    }

    private static func parseEntry(
        _ key: String,
        _ valueText: String,
        into sections: inout [String: [String: TOMLValue]],
        section: String,
        lineNumber: Int
    ) throws {
        guard isValidBareKey(key) else {
            throw TOMLParseError(line: lineNumber, message: "invalid key '\(key)'")
        }
        if sections[section]?[key] != nil {
            throw TOMLParseError(
                line: lineNumber,
                message: "duplicate key '\(key)' in section [\(section.isEmpty ? "<root>" : section)]"
            )
        }
        let value = try parseValue(valueText, of: key, lineNumber: lineNumber)
        sections[section, default: [:]][key] = value
    }

    // MARK: - Value parsing

    private static func parseValue(_ text: String, of key: String, lineNumber: Int) throws -> TOMLValue {
        if text == "true" {
            return .boolean(true)
        }
        if text == "false" {
            return .boolean(false)
        }
        if text.hasPrefix("\"") {
            return .string(try parseStringLiteral(text, of: key, lineNumber: lineNumber))
        }
        throw TOMLParseError(
            line: lineNumber,
            message: "unsupported value '\(text)' for '\(key)', as only true, false and \"quoted strings\" can be read"
        )
    }

    /// What each character means after a backslash.
    private static let escapes: [Character: Character] = ["\"": "\"", "\\": "\\", "n": "\n", "t": "\t"]

    private static func parseStringLiteral(_ text: String, of key: String, lineNumber: Int) throws -> String {
        guard text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2 else {
            throw TOMLParseError(line: lineNumber, message: "malformed string for '\(key)': \(text)")
        }
        let body = text.dropFirst().dropLast()
        var result = ""
        var escape = false
        for char in body {
            if escape {
                guard let meant = escapes[char] else {
                    throw TOMLParseError(
                        line: lineNumber,
                        message: "unsupported escape sequence \\\(char) for '\(key)'"
                    )
                }
                result.append(meant)
                escape = false
                continue
            }
            if char == "\\" {
                escape = true
                continue
            }
            if char == "\"" {
                throw TOMLParseError(line: lineNumber, message: "malformed string for '\(key)': \(text)")
            }
            result.append(char)
        }
        if escape {
            throw TOMLParseError(line: lineNumber, message: "unterminated escape in the string for '\(key)'")
        }
        return result
    }

    // MARK: - Comment + key validation

    /// Strip a line-trailing `# comment`. `#` inside a double-quoted
    /// string is literal. Backslash escapes inside strings are honoured
    /// so `"path\"with\"quotes"` doesn't false-trigger end-of-string.
    private static func stripComment(from line: String) -> String {
        var inString = false
        var escape = false
        for (offset, char) in line.enumerated() {
            if escape {
                escape = false
                continue
            }
            if inString {
                if char == "\\" {
                    escape = true
                    continue
                }
                if char == "\"" {
                    inString = false
                }
                continue
            }
            if char == "\"" {
                inString = true
                continue
            }
            if char == "#" {
                return String(line.prefix(offset))
            }
        }
        return line
    }

    private static func isValidBareKey(_ key: String) -> Bool {
        guard !key.isEmpty else { return false }
        return key.allSatisfy { char in
            char.isLetter || char.isNumber || char == "_" || char == "-"
        }
    }
}
