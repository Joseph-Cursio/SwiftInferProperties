import SwiftInferCore
import SwiftSyntax

/// Output of `AssertAfterDoubleApplyDetector.detect(in:)`. M2.3 wraps
/// it in a `LiftedSuggestion` whose cross-validation key matches
/// `IdempotenceTemplate`'s production-side key for the same callee.
public struct DetectedIdempotence: Equatable, Sendable {

    /// The callee name for `f`. Source surface name; member-access call
    /// sites surface the *member* name (e.g. `s.normalized()` →
    /// `"normalized"`).
    public let calleeName: String

    /// The input identifier name — the value `f` was applied to. Always
    /// set; both shapes surface a concrete identifier here.
    public let inputBindingName: String

    public let assertionLocation: SwiftInferCore.SourceLocation

    /// How the test wrote the call. `nil` means *not recorded*.
    public let call: WrittenCall?

    public init(
        calleeName: String,
        inputBindingName: String,
        assertionLocation: SwiftInferCore.SourceLocation,
        call: WrittenCall? = nil
    ) {
        self.calleeName = calleeName
        self.inputBindingName = inputBindingName
        self.assertionLocation = assertionLocation
        self.call = call
    }
}

/// PRD §7.3 "Assert-after-Double-Apply → idempotence" detector. Runs
/// against the **property region** of a sliced test (not the raw body),
/// mirroring `AssertAfterTransformDetector`'s shape.
///
/// **Recognized shapes:**
/// - **Explicit** (three lines):
///   ```
///   let once = normalize(input)    // f(x)
///   let twice = normalize(once)    // f(f(x))
///   XCTAssertEqual(once, twice)    // or (twice, once)
///   ```
/// - **Collapsed** (one assertion line):
///   ```
///   XCTAssertEqual(normalize(normalize(input)), normalize(input))
///   #expect(normalize(normalize(input)) == normalize(input))
///   ```
///
/// The law can be split at any other point too (`SlicedTestBody.firstReading`).
///
/// **Single-callee invariant.** Outer `f` and inner `f` must be the same
/// callee name. A
/// `XCTAssertEqual(normalize(canonicalize(s)), canonicalize(s))` is
/// rejected — different callees aren't a double-apply, they're a
/// composition.
///
/// **Tautology rejection.** `XCTAssertEqual(f(s), f(s))` doesn't carry
/// the doubled side and is rejected at the first guard (the "doubled"
/// side's argument isn't a function call).
///
/// **Out of scope for M2.1:** receivers swapping mid-chain;
/// side-effecting transforms.
public enum AssertAfterDoubleApplyDetector {

    /// Idempotence (`f(f(x)) == f(x)`) asserted by `slice`, collapsed or across three lines.
    public static func detect(in slice: SlicedTestBody) -> [DetectedIdempotence] {
        slice.firstReading(detectCollapsed).map { [$0] } ?? []
    }

    // MARK: - Collapsed shape

    /// `XCTAssertEqual(f(f(x)), f(x))` /
    /// `#expect(f(f(x)) == f(x))` — one assertion-line shape.
    private static func detectCollapsed(assertion: AssertionInvocation) -> DetectedIdempotence? {
        switch assertion.kind {
        case .xctAssertEqual:
            return collapsedFromTwoArguments(
                lhs: assertion.arguments.first,
                rhs: assertion.arguments.dropFirst().first,
                location: assertion.location
            )

        case .expectMacro:
            guard let firstArg = assertion.arguments.first else {
                return nil
            }
            return collapsedFromEqualityExpression(firstArg, location: assertion.location)

        case .xctAssertTrue, .xctAssert, .xctAssertNotNil, .xctAssertNil,
                .xctAssertLessThan, .xctAssertLessThanOrEqual,
                .xctAssertNotEqual, .xctAssertGreaterThan,
                .xctAssertGreaterThanOrEqual, .xctAssertFalse,
                .requireMacro:
            return nil
        }
    }

    private static func collapsedFromTwoArguments(
        lhs: ExprSyntax?,
        rhs: ExprSyntax?,
        location: SwiftInferCore.SourceLocation
    ) -> DetectedIdempotence? {
        guard let lhs, let rhs else {
            return nil
        }
        if let detected = collapsedDoubleApply(doubled: lhs, single: rhs, location: location) {
            return detected
        }
        return collapsedDoubleApply(doubled: rhs, single: lhs, location: location)
    }

    private static func collapsedFromEqualityExpression(
        _ expr: ExprSyntax,
        location: SwiftInferCore.SourceLocation
    ) -> DetectedIdempotence? {
        guard let operands = expr.equalityOperands else {
            return nil
        }
        return collapsedFromTwoArguments(
            lhs: operands.lhs,
            rhs: operands.rhs,
            location: location
        )
    }

    /// Try to interpret `doubled` as `f(f(x))` and `single` as `f(x)`
    /// where both `f`s match and both `x`s match.
    private static func collapsedDoubleApply(
        doubled: ExprSyntax,
        single: ExprSyntax,
        location: SwiftInferCore.SourceLocation
    ) -> DetectedIdempotence? {
        guard let outerCall = doubled.as(FunctionCallExprSyntax.self),
              let outerName = outerCall.calledExpression.trailingIdentifierName,
              let outerArg = outerCall.arguments.first?.expression,
              let innerCall = outerArg.as(FunctionCallExprSyntax.self),
              innerCall.appliesSameFunction(as: outerCall),
              let innerArg = innerCall.arguments.first?.expression,
              let innerInput = innerArg.as(DeclReferenceExprSyntax.self),
              let singleCall = single.as(FunctionCallExprSyntax.self),
              singleCall.appliesSameFunction(as: outerCall),
              let singleArg = singleCall.arguments.first?.expression,
              let singleInput = singleArg.as(DeclReferenceExprSyntax.self),
              singleInput.baseName.text == innerInput.baseName.text else {
            return nil
        }
        return DetectedIdempotence(
            calleeName: outerName,
            inputBindingName: innerInput.baseName.text,
            assertionLocation: location,
            call: WrittenCall(outerCall)
        )
    }
}
