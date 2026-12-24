import SwiftSyntax

extension FunctionCallExprSyntax {

    /// Whether nothing uses what this call returns, so that it is made for its effect:
    /// `codec.reset()`, `_ = codec.advance()`, `rules.forEach { codec.register($0) }`.
    ///
    /// A closure's only expression is what the closure returns, so it counts only where the call that
    /// takes the closure is itself discarded: not in `let all = values.map { codec.encode($0) }`.
    var isDiscarded: Bool {
        var node = Syntax(self)
        while let parent = node.parent {
            if let item = parent.as(CodeBlockItemSyntax.self) {
                guard let list = item.parent?.as(CodeBlockItemListSyntax.self), list.count == 1,
                      let closure = list.parent?.as(ClosureExprSyntax.self) else { return true }
                return closure.receivingCall?.isDiscarded ?? false
            }
            if let elements = parent.as(ExprListSyntax.self) {
                // `_ = codec.advance()`
                guard elements.count == 3, elements.first?.is(DiscardAssignmentExprSyntax.self) == true else {
                    return false
                }
            } else if !parent.is(TryExprSyntax.self), !parent.is(AwaitExprSyntax.self),
                      !parent.is(SequenceExprSyntax.self), !parent.is(OptionalChainingExprSyntax.self) {
                return false
            }
            node = parent
        }
        return false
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
