import SwiftSyntax

/// The names declared with `var` in what it walks.
final class VariableCollector: SyntaxVisitor {
    private(set) var names: Set<String> = []

    override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
        if node.isVariable { names.insert(node.identifier.text) }
        return .skipChildren
    }
}

private extension IdentifierPatternSyntax {
    /// Whether the nearest `let` or `var` around this name is a `var`.
    var isVariable: Bool {
        var node = parent
        while let current = node {
            if let declaration = current.as(VariableDeclSyntax.self) {
                return declaration.bindingSpecifier.tokenKind == .keyword(.var)
            }
            if let condition = current.as(OptionalBindingConditionSyntax.self) {
                return condition.bindingSpecifier.tokenKind == .keyword(.var)
            }
            if let pattern = current.as(ValueBindingPatternSyntax.self) {
                return pattern.bindingSpecifier.tokenKind == .keyword(.var)
            }
            if current.is(CodeBlockItemSyntax.self) { return false }
            node = current.parent
        }
        return false
    }
}
