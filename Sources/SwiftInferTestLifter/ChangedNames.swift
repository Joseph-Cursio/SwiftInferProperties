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
/// called on a `var` counts as a change. A method can't change a `let`, unless it holds a class or an
/// actor (`ReferenceTypes`). An assignment to a member counts whichever it is, and so does a standard
/// method that always changes its value, such as `append`.
///
/// A property of the test case is a `var` in most suites, whether or not anything changes it, so a
/// method called on one counts only if its result is discarded: `codec.reset()`, but not
/// `let other = codec.encode(second)`. The same goes for a `let` that holds a reference, since most
/// calls on a coder or a view model change nothing that a law reads.
///
/// A call to one of the test's own helpers changes what the helper's body does (`CalledHelpers`).
final class ChangedNames: SyntaxVisitor {

    /// Names that some statement assigns to, writes through or passes `inout`.
    private(set) var assigned: Set<String> = []

    /// Names that some method is called on.
    private(set) var called: Set<String> = []

    /// Those where a call's result is discarded.
    private(set) var calledForEffect: Set<String> = []

    /// Calls that may be to a helper of the test's.
    private var helperCalls: Set<HelperCall> = []

    /// The calls that make a step of the law, which are let off: `wire.unpacked()` in
    /// `let back = wire.unpacked()`, and both calls in `let sum = xs.reversed().reduce(0, add)`, when
    /// the assertion depends on `back` and `sum`.
    private var steps: Set<SyntaxIdentifier> = []

    /// The names that each scope inside the statement, around the current node, has for itself.
    private var innerNames: [Set<String>] = []

    /// The names `item` may change.
    ///
    /// - Parameters:
    ///   - declared: The names that the test declares.
    ///   - isStep: Whether `item` binds a name that the assertion depends on.
    static func changed(
        by item: CodeBlockItemSyntax,
        declared: ScopeNames,
        in context: TestContext,
        isStep: Bool = false
    ) -> Set<String> {
        if item.addsTeardown { return [] }
        let visitor = ChangedNames(viewMode: .sourceAccurate)
        visitor.steps = isStep ? item.boundCalls : []
        visitor.walk(item)
        var changed = visitor.assigned.union(visitor.called.intersection(declared.variables))
        let candidates = visitor.calledForEffect.subtracting(changed).subtracting(["self", "Self"])
        if !candidates.isEmpty {
            let fixed = FixedProperties.types(around: item)
            changed.formUnion(candidates.filter { name in
                if declared.all.contains(name) { return context.references.includesAny(of: declared.types[name] ?? []) }
                if let types = fixed[name.unqualified] { return context.references.includesAny(of: types) }
                // A property that can be set, or a name that may be one. `Codec.register(rule)` is
                // called on a type.
                return name.contains(".") || name.first?.isUppercase == false
            })
        }
        for call in visitor.helperCalls {
            changed.formUnion(context.helpers.changes(by: call, around: item, in: context))
        }
        return changed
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
        if let call = HelperCall(node) { helperCalls.insert(call) }
        if !steps.contains(node.id), let base = node.calledExpression.as(MemberAccessExprSyntax.self)?.base {
            let names = outside(base.rootNames)
            called.formUnion(names)
            if node.isDiscarded { calledForEffect.formUnion(names) }
            if node.changesItsValue { assigned.formUnion(names.subtracting(["self", "Self"])) }
        }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { enter(node) }
    override func visitPost(_: ClosureExprSyntax) { innerNames.removeLast() }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind { enter(node) }
    override func visitPost(_: CodeBlockSyntax) { innerNames.removeLast() }

    override func visit(_ node: SwitchCaseSyntax) -> SyntaxVisitorContinueKind { enter(node) }
    override func visitPost(_: SwitchCaseSyntax) { innerNames.removeLast() }

    private func enter(_ scope: some SyntaxProtocol) -> SyntaxVisitorContinueKind {
        innerNames.append(ScopeNames(of: Syntax(scope)).all)
        return .visitChildren
    }

    /// `names` without those of the scopes inside the statement: in `pack(value) { $0.strict = true }`,
    /// `$0` is nothing that the test can compare.
    private func outside(_ names: Set<String>) -> Set<String> {
        names.filter { name in !name.hasPrefix("$") && !innerNames.contains { $0.contains(name) } }
    }
}

private extension String {

    /// `codec` for `self.codec`.
    var unqualified: String {
        guard let dot = firstIndex(of: ".") else { return self }
        return String(self[index(after: dot)...])
    }
}

private extension CodeBlockItemSyntax {

    /// Whether this only sets up what happens once the test is done.
    var addsTeardown: Bool {
        let call = item.as(FunctionCallExprSyntax.self)?.calledExpression
        return call?.trailingIdentifierName == "addTeardownBlock"
    }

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

private extension ExprSyntax {

    /// Whether this is an operator that writes to what is on its left: `=`, `+=`, `&+=`, `??=`.
    var assigns: Bool {
        if self.is(AssignmentExprSyntax.self) { return true }
        guard let text = self.as(BinaryOperatorExprSyntax.self)?.operator.text else { return false }
        let comparisons = ["==", "!=", "<=", ">=", "===", "!==", "~=", ".==", ".!=", ".<=", ".>="]
        return text.hasSuffix("=") && !comparisons.contains(text)
    }

    /// The names a place starts from: `back` in `back.items[0]`, `back?.stamp` and `back!.stamp`, both
    /// names in `(back, rest)`. In `self.size` it is `self.size` (`PlaceNames`).
    var rootNames: Set<String> {
        if let name = self.as(DeclReferenceExprSyntax.self) { return [name.baseName.text] }
        if let member = self.as(MemberAccessExprSyntax.self) {
            return member.propertyOfSelf.map { [$0] } ?? member.base?.rootNames ?? []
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
