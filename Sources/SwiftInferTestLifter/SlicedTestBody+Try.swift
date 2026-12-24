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
    /// the test counted for nothing. A test that passes got its value back whichever spelling it
    /// uses, so all three state the same law, over the inputs that don't throw. `RoundTripTemplate`
    /// already warns that a throwing side narrows the domain to those.
    ///
    /// **`await` stays.** An async law is admitted only on a `@ClockDeterministic` claim, which a
    /// test's body doesn't make.
    ///
    /// `setup` is left as it is: neither round-trip detector reads it.
    func droppingTry() -> Self {
        let dropper = TryDropper(viewMode: .sourceAccurate)
        return Self(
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
    }
}
