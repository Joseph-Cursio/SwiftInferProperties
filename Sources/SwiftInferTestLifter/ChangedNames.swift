import SwiftSyntax

/// The names whose values a statement may change.
///
/// ```swift
/// let wire = pack(value)
/// var back = unpack(wire)
/// back.stamp = value.stamp
/// #expect(back == value)
/// ```
///
/// This is not `unpack(pack(value)) == value`. The author patches `back` because the round trip loses
/// the stamp, so reading the law off the bindings would count the test for what it shows to be false.
///
/// **Precision over recall.** A syntactic pass can't tell a mutating method from another, so any method
/// called on a `var` counts as a change. A method can't change a `let`, unless it holds a reference;
/// that is left alone, since calls on a coder or a view model are everywhere and seldom change what a
/// law reads. An assignment to a member counts whichever it is.
final class ChangedNames: SyntaxVisitor {

    /// Names that some statement assigns to, writes through or passes `inout`.
    private(set) var assigned: Set<String> = []

    /// Names that some method is called on.
    private(set) var called: Set<String> = []

    /// The calls that make a step of the law, which are let off: `wire.unpacked()` in
    /// `let back = wire.unpacked()`, and both calls in `let sum = xs.reversed().reduce(0, add)`, when
    /// the assertion depends on `back` and `sum`.
    private var steps: Set<SyntaxIdentifier> = []

    /// The names that each closure around the current node has for itself.
    private var closureNames: [Set<String>] = []

    /// The names `item` may change, given the names that are `var`s.
    ///
    /// - Parameter isStep: Whether `item` binds a name that the assertion depends on.
    static func changed(
        by item: CodeBlockItemSyntax,
        variables: Set<String>,
        isStep: Bool
    ) -> Set<String> {
        let visitor = ChangedNames(viewMode: .sourceAccurate)
        visitor.steps = isStep ? item.boundCalls : []
        visitor.walk(item)
        return visitor.assigned.union(visitor.called.intersection(variables))
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        for (index, element) in elements.enumerated().dropFirst() where element.assigns {
            assigned.formUnion(outside(elements[index - 1].rootNames))
        }
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.assigns { assigned.formUnion(outside(node.leftOperand.rootNames)) }
        return .visitChildren
    }

    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
        assigned.formUnion(outside(node.expression.rootNames))
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if !steps.contains(node.id), let base = node.calledExpression.as(MemberAccessExprSyntax.self)?.base {
            called.formUnion(outside(base.rootNames))
        }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        closureNames.append(node.ownNames)
        return .visitChildren
    }

    override func visitPost(_: ClosureExprSyntax) {
        closureNames.removeLast()
    }

    /// `names` without a closure's own: in `pack(value) { $0.strict = true }`, `$0` is nothing that
    /// the test can compare.
    private func outside(_ names: Set<String>) -> Set<String> {
        closureNames.reduce(names) { $0.subtracting($1) }.filter { !$0.hasPrefix("$") }
    }
}

private extension CodeBlockItemSyntax {

    /// The call that `let back = try wire.unpacked()` binds, and any that it is chained on.
    var boundCalls: Set<SyntaxIdentifier> {
        guard let binding = item.as(VariableDeclSyntax.self)?.bindings.first,
              var value = binding.initializer?.value else { return [] }
        while let tried = value.as(TryExprSyntax.self) { value = tried.expression }
        var calls: Set<SyntaxIdentifier> = []
        while let call = value.as(FunctionCallExprSyntax.self) {
            calls.insert(call.id)
            guard let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base else { break }
            value = base
        }
        return calls
    }
}

private extension ClosureExprSyntax {
    /// The closure's parameters, and the names its own statements bind.
    var ownNames: Set<String> {
        var names = Set(statements.compactMap { Slicer.boundName(of: $0)?.name })
        switch signature?.parameterClause {
        case .simpleInput(let parameters):
            names.formUnion(parameters.map(\.name.text))

        case .parameterClause(let clause):
            names.formUnion(clause.parameters.map { ($0.secondName ?? $0.firstName).text })

        case nil:
            break
        }
        return names
    }
}

private extension ExprSyntax {

    /// Whether this is an operator that writes to what is on its left: `=`, `+=`, `&+=`, `??=`.
    var assigns: Bool {
        if self.is(AssignmentExprSyntax.self) { return true }
        guard let text = self.as(BinaryOperatorExprSyntax.self)?.operator.text else { return false }
        let comparisons = ["==", "!=", "<=", ">=", "===", "!==", "~=", ".==", ".!=", ".<=", ".>="]
        return text.hasSuffix("=") && !comparisons.contains(text)
    }

    /// The names a place starts from: `back` in `back.items[0]`, `back?.stamp` and `back!.stamp`, both
    /// names in `(back, rest)`. In `self.size` it is `size`, which the test may also call just that.
    var rootNames: Set<String> {
        if let name = self.as(DeclReferenceExprSyntax.self) { return [name.baseName.text] }
        if let member = self.as(MemberAccessExprSyntax.self) {
            guard let base = member.base else { return [] }
            return base.trimmedDescription == "self" ? [member.declName.baseName.text] : base.rootNames
        }
        if let element = self.as(SubscriptCallExprSyntax.self) { return element.calledExpression.rootNames }
        if let optional = self.as(OptionalChainingExprSyntax.self) { return optional.expression.rootNames }
        if let forced = self.as(ForceUnwrapExprSyntax.self) { return forced.expression.rootNames }
        if let tuple = self.as(TupleExprSyntax.self) {
            return tuple.elements.reduce(into: []) { $0.formUnion($1.expression.rootNames) }
        }
        return []
    }
}
