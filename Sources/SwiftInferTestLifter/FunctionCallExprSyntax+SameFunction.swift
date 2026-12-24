import SwiftSyntax

extension FunctionCallExprSyntax {

    /// Whether this call and `other` apply the same function to their first arguments.
    ///
    /// A law about `f(f(x))` needs both calls to be the same `f`, and that takes more than the name:
    ///
    /// ```swift
    /// #expect(step(step(state, .load), .noop) == step(state, .load))   // other arguments differ
    /// #expect(strict.clean(loose.clean(x)) == loose.clean(x))          // receivers differ
    /// ```
    ///
    /// `step(_, .noop)` and `step(_, .load)` are two functions of the state, so neither line says that
    /// one of them is idempotent. The labels, the other arguments, the trailing closures and the
    /// receiver all have to match. `self.f` and `Self.f` are `f`.
    ///
    /// With no arguments the receiver is the value (`consumedValueExpression`), as in
    /// `x.reversed().reversed() == x`, so there the receivers are left out.
    func appliesSameFunction(as other: Self) -> Bool {
        let receiverIsValue = arguments.isEmpty && other.arguments.isEmpty
        return matches(other, exceptFirst: 1)
            && (receiverIsValue || receiverTokens == other.receiverTokens)
    }

    /// Whether this call and `other` apply the same function of two operands, `f(a, b)` or `a.f(b)`,
    /// whatever the operands are.
    ///
    /// `sub(a, from: b) == sub(b, minus: a)` and `left.merge(a, b) == right.merge(b, a)` swap the
    /// operands of two functions, so neither says that one of them is commutative.
    func appliesSameOperation(as other: Self) -> Bool {
        let receiverIsOperand = arguments.count == 1 && other.arguments.count == 1
        return matches(other, exceptFirst: 2)
            && (receiverIsOperand || receiverTokens == other.receiverTokens)
    }

    /// Whether the names, the labels, the trailing closures, and the arguments after the first
    /// `count` are the same.
    private func matches(_ other: Self, exceptFirst count: Int) -> Bool {
        guard let name = calledExpression.trailingIdentifierName else { return false }
        return name == other.calledExpression.trailingIdentifierName
            && fixedPartTokens(exceptFirst: count) == other.fixedPartTokens(exceptFirst: count)
    }

    /// Whether the first argument is all this call is given. A `nil` adds nothing.
    ///
    /// `take(xs, 10).count == xs.count` holds because of the 10, so it doesn't say that `take` keeps
    /// the count, and the law as it is suggested has no place for the 10.
    var isGivenOneValue: Bool {
        trailingClosure == nil && additionalTrailingClosures.isEmpty
            && arguments.dropFirst().allSatisfy { $0.expression.is(NilLiteralExprSyntax.self) }
    }

    /// What the function is called on, or nothing for a free function or one of `self`'s.
    private var receiverTokens: [String] {
        guard let base = calledExpression.as(MemberAccessExprSyntax.self)?.base else { return [] }
        let tokens = base.tokenTexts
        return tokens == ["self"] || tokens == ["Self"] ? [] : tokens
    }

    /// Everything the call is given except the values of its first `count` arguments.
    private func fixedPartTokens(exceptFirst count: Int) -> [[String]] {
        var parts = arguments.enumerated().map { index, argument in
            [argument.label?.text ?? ""] + (index < count ? [] : argument.expression.tokenTexts)
        }
        parts.append(trailingClosure?.tokenTexts ?? [])
        parts += additionalTrailingClosures.map(\.tokenTexts)
        return parts
    }
}

private extension SyntaxProtocol {
    /// The code without its spacing.
    var tokenTexts: [String] {
        tokens(viewMode: .sourceAccurate).map(\.text)
    }
}
