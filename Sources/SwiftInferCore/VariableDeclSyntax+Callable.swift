import SwiftSyntax

extension VariableDeclSyntax {

    /// The names it declares that a call in another file could run without an instance: those of a global or
    /// static variable, unless the declaration shows a value nobody can call, such as `"Update"`.
    func namesWithoutInstance(isMember: Bool) -> [String] {
        let isStatic = modifiers.contains { [.keyword(.static), .keyword(.class)].contains($0.name.tokenKind) }
        // `private(set)` hides only the setter.
        let isPrivate = modifiers.contains {
            [.keyword(.private), .keyword(.fileprivate)].contains($0.name.tokenKind) && $0.detail == nil
        }
        guard isStatic || !isMember, !isPrivate else { return [] }
        return bindings.filter { !$0.isPlainValue }.flatMap { Self.names(in: $0.pattern) }
    }

    private static func names(in pattern: PatternSyntax) -> [String] {
        if let name = pattern.as(IdentifierPatternSyntax.self) {
            return [DeclaredNames.withoutBackticks(name.identifier.text)]
        }
        return pattern.as(TuplePatternSyntax.self)?.elements.flatMap { names(in: $0.pattern) } ?? []
    }
}

private extension PatternBindingSyntax {

    /// Whether the value is a string, number or the like, or a type's made from those: `Color("Accent")`.
    var isPlainValue: Bool {
        if let type = typeAnnotation?.type {
            return ["Bool", "Double", "Float", "Int", "String"].contains(type.trimmedDescription)
        }
        guard let value = initializer?.value, !Self.isLiteral(value) else { return initializer != nil }
        guard let call = value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              !call.arguments.isEmpty, call.arguments.allSatisfy({ Self.isLiteral($0.expression) })
        else { return false }
        let name = call.calledExpression.trimmedDescription.split(separator: ".").last
        return name?.first?.isUppercase == true
    }

    static func isLiteral(_ value: ExprSyntax) -> Bool {
        switch value.kind {
        case .stringLiteralExpr, .integerLiteralExpr, .floatLiteralExpr, .booleanLiteralExpr: true
        default: false
        }
    }
}
