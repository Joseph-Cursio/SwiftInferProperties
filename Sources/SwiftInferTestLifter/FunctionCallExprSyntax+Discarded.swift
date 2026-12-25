import SwiftSyntax

extension FunctionCallExprSyntax {

    /// Whether nothing uses what this call returns, so that it is made for its effect:
    /// `codec.reset()`, `_ = codec.advance()`, `rules.forEach { codec.register($0) }`.
    ///
    /// The only expression of a closure, a function or a branch is what that gives back, so it counts
    /// only where that is discarded too: not in `let all = values.map { codec.encode($0) }`, nor in
    /// `func pack(_ value: Doc) -> Wire { codec.pack(value) }`.
    var isDiscarded: Bool { Self.isDiscarded(Syntax(self)) }

    private static func isDiscarded(_ expression: Syntax) -> Bool {
        var node = expression
        while let parent = node.parent {
            if let item = parent.as(CodeBlockItemSyntax.self) { return givesNothingBack(item) }
            if let elements = parent.as(ExprListSyntax.self) {
                // `_ = codec.advance()`
                guard elements.count == 3, elements.first?.is(DiscardAssignmentExprSyntax.self) == true else {
                    return false
                }
            } else if !passesOn(parent) {
                return false
            }
            node = parent
        }
        return false
    }

    /// Whether `node` has the value of the expression in it.
    private static func passesOn(_ node: Syntax) -> Bool {
        switch node.kind {
        // `else if` is an `if` in an `if`.
        case .tryExpr, .awaitExpr, .sequenceExpr, .optionalChainingExpr, .expressionStmt, .ifExpr:
            true

        default:
            false
        }
    }

    /// Whether the value of `item`, an expression, is not what the code around it gives back.
    private static func givesNothingBack(_ item: CodeBlockItemSyntax) -> Bool {
        guard let list = item.parent?.as(CodeBlockItemListSyntax.self), list.count == 1,
              let scope = list.parent else { return true }
        if let closure = scope.as(ClosureExprSyntax.self) { return closure.receivingCall?.isDiscarded ?? false }
        if let function = scope.parent?.as(FunctionDeclSyntax.self) {
            let result = function.signature.returnClause?.type.trimmedDescription
            return [nil, "Void", "()"].contains(result)
        }
        if let branch = scope.parent?.as(IfExprSyntax.self) { return isDiscarded(Syntax(branch)) }
        if scope.is(SwitchCaseSyntax.self), let choice = scope.parent?.parent { return isDiscarded(choice) }
        return true
    }

    /// Whether the method called is a standard one that changes the value it is called on, whatever
    /// declares that value: `append` changes `rules` in `codec.rules.append(r)` though `codec` be a
    /// `let`, which then holds a class. Some of the names also belong to methods that return a changed
    /// copy, so those count only where the result is discarded.
    var changesItsValue: Bool {
        guard let name = calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text else {
            return false
        }
        return Self.takingNames.contains(name) || (Self.mutatingNames.contains(name) && isDiscarded)
    }

    private static let takingNames: Set<String> = ["popFirst", "popLast", "removeFirst", "removeLast"]

    private static let mutatingNames: Set<String> = [
        "append", "formIntersection", "formSymmetricDifference", "formUnion", "insert", "merge", "negate",
        "remove", "removeAll", "removeSubrange", "removeValue", "replaceSubrange", "reverse", "shuffle",
        "sort", "subtract", "swapAt", "toggle", "update", "updateValue",
    ]
}

private extension ClosureExprSyntax {

    /// The call that this closure is an argument of.
    var receivingCall: FunctionCallExprSyntax? {
        if let call = parent?.as(FunctionCallExprSyntax.self) { return call }
        if let labeled = parent?.as(MultipleTrailingClosureElementSyntax.self) {
            return labeled.parent?.parent?.as(FunctionCallExprSyntax.self)
        }
        return parent?.as(LabeledExprSyntax.self)?.parent?.parent?.as(FunctionCallExprSyntax.self)
    }
}
