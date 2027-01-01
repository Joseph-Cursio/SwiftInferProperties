import Foundation
import SwiftInferCore

/// A numeric result whose doc comment states the range it lies in — and the law that it does.
///
/// ## Why this template exists
///
/// Measured on SwiftLintRuleStudioCore's `AnalysisProgress`:
///
/// ```swift
/// /// Fraction of files processed (0.0 to 1.0)
/// public var progress: Double {
///     guard let total = totalFiles, total > 0 else { return 0.0 }
///     return Double(filesProcessed) / Double(total)
/// }
/// ```
///
/// No test called it, and the doc comment is the only contract it has. It is also one the code
/// does not keep: nothing clamps `filesProcessed` to `totalFiles`, so the fraction exceeds 1.0
/// for any snapshot that over-counts. A guard negated by a mutant divides by zero and returns
/// NaN or infinity, which the range rejects too.
///
/// ## Not a conjecture
///
/// Every other name-read law in the catalogue guesses at intent. This one does not: the author
/// wrote the range down. A failure is either a bug in the code or a doc comment that no longer
/// describes it — and both are worth a reader's time. So it scores Likely on the docstring alone.
///
/// The bounds are read from the shapes doc comments use — `(0.0 to 1.0)`, `0...1`, `[0, 1]`,
/// `between 0 and 100`, `from 0 to 100` — and only when exactly one range is stated, with the
/// lower bound below the upper. A half-open `0..<1` states a different law and is not read.
/// Nor is a range given for an argument, or one that its own sentence denies (#850).
public enum DocumentedRangeTemplate {

    /// The name this template's suggestions carry: `documented-range`.
    public static let templateName = "documented-range"

    /// Return types a documented range is read for: the fixed-width integers and the floating-point types.
    public static let numericCodomains: Set<String> = FixedWidthIntegerNames.signed
        .union(["UInt", "UInt8", "UInt16", "UInt32", "UInt64", "Double", "Float", "CGFloat"])

    /// The `documented-range` suggestion for `summary`, or `nil` when the template does not apply.
    public static func suggest(for summary: FunctionSummary) -> Suggestion? {
        ConstraintRunner.suggest(constraint: makeConstraint(), subject: summary)
    }

    /// The `documented-range` template as a constraint: applicability, signals, evidence and identity.
    public static func makeConstraint() -> Constraint<FunctionSummary> {
        Constraint<FunctionSummary>(
            templateName: "documented-range",
            appliesTo: { statedRange(for: $0) != nil },
            signals: Self.signals(for:),
            evidence: { [$0.inferenceEvidence] },
            identity: { summary in
                SuggestionIdentity(
                    canonicalInput: "documented-range|" + IdempotenceTemplate.canonicalSignature(of: summary)
                )
            },
            carrier: { $0.containingTypeName },
            carrierType: { $0.parameters.first?.typeText ?? $0.containingTypeName },
            caveats: { summary in Self.makeCaveats(for: summary) },
            match: { statedRange(for: $0).map(TemplateMatch.documentedRange) }
        )
    }

    /// The range `summary`'s doc comment states, when the shape admits the law.
    static func statedRange(for summary: FunctionSummary) -> DocumentedRange? {
        guard !summary.isMutating, !summary.isAsync, !summary.isThrows,
              let returnType = summary.returnTypeText, numericCodomains.contains(returnType),
              summary.parameters.allSatisfy({ !$0.isInout }),
              !summary.parameters.isEmpty || summary.containingTypeName != nil,
              let doc = summary.docComment,
              let range = statedRange(in: doc) else { return nil }
        // The codomain rides along so a stub can round the bounds the way the result rounds
        // (`DocumentedRange.checkedBounds`); prose alone cannot say what type it describes.
        return DocumentedRange(lower: range.lower, upper: range.upper, resultTypeName: returnType)
    }

    private static let number = #"(-?\d+(?:\.\d+)?)"#

    private static let shapes: [String] = [
        #"\(\s*"# + number + #"\s+(?:to|through)\s+"# + number + #"\s*\)"#,
        number + #"\s*(?:\.\.\.|…)\s*"# + number,
        #"\[\s*"# + number + #"\s*,\s*"# + number + #"\s*\]"#,
        #"\bbetween\s+"# + number + #"\s+and\s+"# + number,
        #"\bfrom\s+"# + number + #"\s+(?:to|through)\s+"# + number,
    ]

    /// The one range `doc` states for the result, or `nil` for none or several.
    ///
    /// When an argument has a different range, one in the prose may be another argument's: "Maps a
    /// progress of 0...1 to a width." beside `- Parameter scale: from 1 to 300`. Then only `- Returns:`
    /// says which is the result's.
    public static func statedRange(in doc: String) -> DocumentedRange? {
        let prose = withoutArgumentItems(doc)
        guard !prose.contains("..<"), let stated = onlyRange(in: ranges(in: prose)) else { return nil }
        let ofArguments = Set(ranges(in: argumentItems(of: doc)).map(\.bounds))
        guard ofArguments.isSubset(of: [stated.bounds]) else {
            return onlyRange(in: ranges(in: returnsItem(of: prose)))?.range
        }
        return stated.range
    }

    /// A range as the comment writes it, with its bounds as numbers.
    private struct StatedRange {
        let range: DocumentedRange
        let bounds: [Double]
    }

    private static func onlyRange(in stated: [StatedRange]) -> StatedRange? {
        Set(stated.map(\.bounds)).count == 1 ? stated.first : nil
    }

    /// The ranges `prose` states and doesn't deny.
    private static func ranges(in prose: String) -> [StatedRange] {
        shapes.flatMap { shape -> [StatedRange] in
            guard let regex = try? NSRegularExpression(pattern: shape, options: .caseInsensitive) else { return [] }
            return regex.matches(in: prose, range: NSRange(prose.startIndex..., in: prose)).compactMap { match in
                guard let statedAt = Range(match.range, in: prose),
                      let lowRange = Range(match.range(at: 1), in: prose),
                      let highRange = Range(match.range(at: 2), in: prose),
                      let low = Double(prose[lowRange]), let high = Double(prose[highRange]), low < high,
                      !isDenied(statedAt, in: prose) else { return nil }
                return StatedRange(
                    range: DocumentedRange(lower: String(prose[lowRange]), upper: String(prose[highRange])),
                    bounds: [low, high]
                )
            }
        }
    }

    static func signals(for summary: FunctionSummary) -> [Signal] {
        guard let range = statedRange(for: summary), let returnType = summary.returnTypeText else { return [] }
        return [
            Signal(
                kind: .docstringCorroboration,
                weight: 40,
                detail: "The doc comment states the range: \(range.lower)...\(range.upper)"
            ),
            Signal(
                kind: .orderedCodomainSignature,
                weight: 20,
                detail: "Numeric result: \(summary.name) -> \(returnType)"
            ),
        ]
    }

    static func makeCaveats(for summary: FunctionSummary) -> [String] {
        let range = statedRange(for: summary).map { "\($0.lower)...\($0.upper)" } ?? "the stated range"
        return [
            "THE LAW IS THE DOC COMMENT'S: the result lies in \(range). It is refutable wherever the "
                + "code does not enforce what the comment promises — an unclamped ratio, a "
                + "division whose guard can be bypassed, NaN or infinity from a zero denominator.",
            "A FAILURE IS A DISAGREEMENT, and either side may be wrong: clamp the code to the "
                + "range, or correct the comment. Inputs the type admits but callers never pass — "
                + "a count above its total — still count; if they are impossible, make the type say so.",
        ]
    }
}
