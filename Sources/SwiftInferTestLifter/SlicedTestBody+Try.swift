import SwiftSyntax

/// Replaces each `try` expression with the expression after it.
private final class TryDropper: SyntaxRewriter {
    override func visit(_ node: TryExprSyntax) -> ExprSyntax {
        visit(node.expression)
    }
}

extension SlicedTestBody {

    /// The same slice with every `try`, `try?` and `try!` dropped, for a detector that reads only
    /// which calls the test makes.
    ///
    /// Coders usually throw, so this is how a round-trip test is usually written:
    ///
    /// ```swift
    /// #expect(try decode(encode(value)) == value)
    /// ```
    ///
    /// `TryExprSyntax` wraps the call the matchers look for, so without this they saw no call and
    /// the test counted for nothing. All three spellings state the same law, over the inputs that
    /// don't throw; `RoundTripTemplate` already warns that a throwing side narrows the domain to
    /// those. (With `try?` on both sides a test also passes when both throw, but its author still
    /// wrote the law down.)
    ///
    /// **`await` stays.** An async law is admitted only on a `@ClockDeterministic` claim, which a
    /// test's body doesn't make.
    ///
    /// `setup` is left as it is. Only the ordering detectors read it, for an `a < b` between two
    /// names, where there is no call to hide.
    func droppingTry() -> Self {
        let dropper = TryDropper(viewMode: .sourceAccurate)
        var slice = Self(
            setup: setup,
            propertyRegion: propertyRegion.map { item in
                dropper.rewrite(item).as(CodeBlockItemSyntax.self) ?? item
            },
            parameterizedValues: parameterizedValues,
            assertion: assertion.map { assertion in
                AssertionInvocation(
                    kind: assertion.kind,
                    arguments: assertion.arguments.map { argument in
                        dropper.rewrite(argument).as(ExprSyntax.self) ?? argument
                    },
                    location: assertion.location
                )
            }
        )
        slice.outdatedNames = outdatedNames
        // By identity, which a rewritten statement loses. An `a < b` is in `setup`, which isn't.
        slice.outdatedStatements = outdatedStatements
        return slice
    }
}
