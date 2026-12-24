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
    func appliesSameFunction(as other: Self) -> Bool {
        guard let name = calledExpression.trailingIdentifierName,
              name == other.calledExpression.trailingIdentifierName else {
            return false
        }
        return receiverTokens == other.receiverTokens && fixedPartTokens == other.fixedPartTokens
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

    /// Everything the call is given except its first argument's value.
    private var fixedPartTokens: [[String]] {
        var parts = [arguments.first?.label.map { [$0.text] } ?? []]
        parts += arguments.dropFirst().map { argument in
            [argument.label?.text ?? ""] + argument.expression.tokenTexts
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
