import Foundation

// Which part of a doc comment speaks of the result, and whether a sentence denies the range in it.
//
// `DocCommentExtractor` joins a comment's lines with spaces, so a list item is known by its bullet
// and its name, not by where its line starts.
extension DocumentedRangeTemplate {

    private static let searchOptions: String.CompareOptions = [.regularExpression, .caseInsensitive]

    /// From `- Parameter x:`, `- Parameters:`, `- Throws:`, `- Precondition:` or `- Requires:` to the
    /// next `- Returns:`, or to the end.
    ///
    /// The joined text no longer says where an item ends, so prose after the last argument is left
    /// out with it. That can lose a range, but can't take an argument's for the result's.
    private static let argumentItems = #"(?:^|\s)[-*+]\s+"#
        + #"(?:Parameter\s+[^\s:]+|Parameters|Throws|Precondition|Requires)\s*:.*?(?=\s[-*+]\s+Returns\s*:|$)"#

    /// From `- Returns:` to the next list item, or to the end.
    private static let returnsItem = #"(?:^|\s)[-*+]\s+Returns\s*:.*?(?=\s[-*+]\s+\w+(?:\s+[^\s:]+)?\s*:|$)"#

    /// The end of a sentence, or the start of a list item such as `- Returns:`. The dots in `0.5`
    /// and `0...1` have no space after them, so they end nothing.
    private static let sentenceBreak = #"[.!?]["')\]]*\s|\s[-*+]\s+\w+\s*:"#

    private static let clauseBreak = #"[,;:()]|\band\b"#

    /// A word that denies, unless what it denies is leaving the range: "never falls outside 0...1"
    /// promises it, and so does "no matter the input".
    private static let negator = #"(?:\b(?:not|never|cannot|no|nor|neither|without)\b|n['’]t\b)"#
        + #"(?!\s+(?:\w+\s+)?(?:leav\w*|outside|exceed\w*|beyond|escap\w*|matter)\b)"#

    /// That the code doesn't see to the range, in any clause after it: "from 0 to 1 (not clamped)".
    private static let notEnsured = negator
        + #"(?:\s+\w+){0,2}?\s+"#
        + #"(?:guarante\w+|enforced?|clamp\w*|limited|checked|kept|bounded|validated|restricted|capped)\b"#
        + #"|\bun(?:clamped|checked|bounded|enforced|limited|validated|restricted|capped)\b"#

    /// A clause that takes the range back: "from 0 to 1, though it isn't always".
    private static let concession = #"\b(?:but|though|although|however)\b[^.!?]*?"# + negator

    /// `doc` without what it says of the arguments and the errors.
    static func withoutArgumentItems(_ doc: String) -> String {
        doc.replacingOccurrences(of: argumentItems, with: "", options: searchOptions)
    }

    /// What `doc` says of the arguments and the errors.
    static func argumentItems(of doc: String) -> String {
        matches(of: argumentItems, in: doc)
    }

    /// What `doc` says under `- Returns:`.
    static func returnsItem(of doc: String) -> String {
        matches(of: returnsItem, in: doc)
    }

    private static func matches(of pattern: String, in text: String) -> String {
        var found: [Substring] = []
        var rest = text[...]
        while let match = rest.range(of: pattern, options: searchOptions), !match.isEmpty {
            found.append(rest[match])
            rest = rest[match.upperBound...]
        }
        return found.joined(separator: " ")
    }

    /// Whether the sentence `range` stands in says that it isn't kept: "Not limited to 0...1."
    ///
    /// Before the range, a negator counts back to a semicolon. After it, one counts in the same clause,
    /// and further on only where it says that the range isn't ensured. So "0...1 is not guaranteed" and
    /// "0...1, but not always" deny the range, and "between 0 and 1, not a percentage" doesn't.
    static func isDenied(_ range: Range<String.Index>, in prose: String) -> Bool {
        var before = prose[..<range.lowerBound]
        while let end = before.range(of: sentenceBreak + "|;", options: searchOptions) {
            before = before[end.upperBound...]
        }
        var sentence = prose[range.upperBound...]
        if let end = sentence.range(of: sentenceBreak, options: searchOptions) {
            sentence = sentence[..<end.lowerBound]
        }
        var clause = sentence
        if let end = clause.range(of: clauseBreak, options: searchOptions) {
            clause = clause[..<end.lowerBound]
        }
        return [(before, negator), (clause, negator), (sentence, notEnsured), (sentence, concession)]
            .contains { text, pattern in text.range(of: pattern, options: searchOptions) != nil }
    }
}
