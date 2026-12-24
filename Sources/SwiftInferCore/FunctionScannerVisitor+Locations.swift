import SwiftSyntax

/// Where a declaration sits, in this scanner's file coordinates.
extension FunctionScannerVisitor {

    /// The keyword's own position, past any comment above it.
    func location(of keyword: TokenSyntax) -> SourceLocation {
        let converted = converter.location(for: keyword.positionAfterSkippingLeadingTrivia)
        return SourceLocation(file: file, line: converted.line, column: converted.column)
    }

    /// Every line of the declaration, attributes included and the doc comment above it not.
    func declaredLines(of node: some SyntaxProtocol) -> ClosedRange<Int> {
        let first = converter.location(for: node.positionAfterSkippingLeadingTrivia).line
        let last = converter.location(for: node.endPositionBeforeTrailingTrivia).line
        return first...max(first, last)
    }
}
