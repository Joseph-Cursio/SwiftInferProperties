import SwiftInferCore
import SwiftSyntax

/// Output of `AssertAfterTransformDetector.detect(in:)`. M1.4 hashes
/// `(forwardCallee, backwardCallee)` into a `LiftedSuggestion.identity`
/// matching `RoundTripTemplate`'s identity for the same function pair.
public struct DetectedRoundTrip: Equatable, Sendable {

    /// The "forward" half of the pair — `f` in `g(f(x)) == x`. Source
    /// surface name; member-access call sites surface the *member* name
    /// (e.g. `encoder.encode(x)` → `"encode"`).
    public let forwardCallee: String

    /// The "backward" half — `g`.
    public let backwardCallee: String

    /// The input identifier name — the value the round-trip closes
    /// over. Always set; `XCTAssertEqual(input, recovered)` shape and
    /// the collapsed shape both surface a concrete identifier here.
    public let inputBindingName: String

    /// The intermediate-bound recovered name — `let recovered = ...`.
    /// `nil` when the collapsed shape is detected (the assertion calls
    /// the backward function inline, no `let recovered` binding exists).
    public internal(set) var recoveredBindingName: String?

    public let assertionLocation: SwiftInferCore.SourceLocation

    /// How the test wrote the two calls. `nil` means *not recorded*.
    public let forwardCall: WrittenCall?
    public let backwardCall: WrittenCall?

    public init(
        forwardCallee: String,
        backwardCallee: String,
        inputBindingName: String,
        recoveredBindingName: String?,
        assertionLocation: SwiftInferCore.SourceLocation,
        forwardCall: WrittenCall? = nil,
        backwardCall: WrittenCall? = nil
    ) {
        self.forwardCallee = forwardCallee
        self.backwardCallee = backwardCallee
        self.inputBindingName = inputBindingName
        self.recoveredBindingName = recoveredBindingName
        self.assertionLocation = assertionLocation
        self.forwardCall = forwardCall
        self.backwardCall = backwardCall
    }
}

/// PRD §7.3 "Assert-after-Transform → round-trip" detector. Runs
/// against the **property region** of a sliced test (not the raw body)
/// and surfaces round-trip patterns the M1.5 cross-validation wiring
/// will hash into a `LiftedSuggestion.identity`.
///
/// **Recognized shapes:**
/// - **Explicit** (three lines):
///   ```
///   let recovered = backward(intermediate)
///   let intermediate = forward(input)   // earlier in source
///   XCTAssertEqual(input, recovered)    // or (recovered, input)
///   ```
/// - **Collapsed** (one assertion line):
///   ```
///   XCTAssertEqual(backward(forward(input)), input)
///   #expect(backward(forward(input)) == input)
///   ```
///
/// Both shapes produce a `DetectedRoundTrip` carrying the forward and
/// backward callee names, the input binding identifier, and the
/// recovered binding identifier (`nil` for the collapsed form).
///
/// **Out of scope for M1:** receivers swapping mid-chain
/// (`a.encode(...)` → `b.decode(...)` where `a != b`); side-effecting
/// transforms; methods bound through computed properties; assertions
/// nested inside `if let` / `guard let` shadowing.
public enum AssertAfterTransformDetector {

    /// Round-trips (`backward(forward(x)) == x`) asserted by `slice`, collapsed or across three lines.
    public static func detect(in slice: SlicedTestBody) -> [DetectedRoundTrip] {
        guard let found = slice.firstReading(detectCollapsed) else {
            return []
        }
        return [naming(recoveredIn: slice.assertion, found)]
    }

    // MARK: - Collapsed shape

    /// `XCTAssertEqual(backward(forward(x)), x)` /
    /// `#expect(backward(forward(x)) == x)` — one assertion-line shape.
    private static func detectCollapsed(assertion: AssertionInvocation) -> DetectedRoundTrip? {
        switch assertion.kind {
        case .xctAssertEqual:
            return collapsedFromTwoArguments(
                lhs: assertion.arguments.first,
                rhs: assertion.arguments.dropFirst().first,
                location: assertion.location
            )

        case .expectMacro:
            // `#expect(LHS == RHS)` — first argument is a binary
            // operator expression with `==` infix.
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
    ) -> DetectedRoundTrip? {
        guard let lhs, let rhs else {
            return nil
        }
        if let detected = collapsedRoundTrip(call: lhs, otherSide: rhs, location: location) {
            return detected
        }
        return collapsedRoundTrip(call: rhs, otherSide: lhs, location: location)
    }

    private static func collapsedFromEqualityExpression(
        _ expr: ExprSyntax,
        location: SwiftInferCore.SourceLocation
    ) -> DetectedRoundTrip? {
        guard let operands = expr.equalityOperands else {
            return nil
        }
        return collapsedFromTwoArguments(
            lhs: operands.lhs,
            rhs: operands.rhs,
            location: location
        )
    }

    /// Try to interpret `call` as `backward(forward(x))` and `otherSide`
    /// as `x`. Returns `nil` if the shape doesn't match.
    private static func collapsedRoundTrip(
        call: ExprSyntax,
        otherSide: ExprSyntax,
        location: SwiftInferCore.SourceLocation
    ) -> DetectedRoundTrip? {
        guard let outerCall = call.as(FunctionCallExprSyntax.self),
              let backwardName = outerCall.calledExpression.trailingIdentifierName,
              let outerArg = outerCall.consumedValueExpression,
              let innerCall = outerArg.as(FunctionCallExprSyntax.self),
              !outerCall.readsOffValue(answeredBy: innerCall),
              !outerCall.firstArgumentIsAPlace,
              let forwardName = innerCall.calledExpression.trailingIdentifierName,
              forwardName != backwardName || innerCall.appliesSameFunction(as: outerCall),
              let innerArg = innerCall.consumedValueExpression,
              let inputText = innerArg.stableValueReferenceText,
              let otherText = otherSide.stableValueReferenceText,
              inputText == otherText else {
            return nil
        }
        return DetectedRoundTrip(
            forwardCallee: forwardName,
            backwardCallee: backwardName,
            inputBindingName: inputText,
            recoveredBindingName: nil,
            assertionLocation: location,
            forwardCall: WrittenCall(innerCall),
            backwardCall: WrittenCall(outerCall)
        )
    }

    /// `found` with the name that `assertion` compares with the input, if it has one.
    private static func naming(
        recoveredIn assertion: AssertionInvocation?,
        _ found: DetectedRoundTrip
    ) -> DetectedRoundTrip {
        guard let operands = assertion?.equatedOperands else { return found }
        var named = found
        named.recoveredBindingName = [operands.lhs, operands.rhs]
            .compactMap { $0.as(DeclReferenceExprSyntax.self)?.baseName.text }
            .first { $0 != found.inputBindingName }
        return named
    }
}
