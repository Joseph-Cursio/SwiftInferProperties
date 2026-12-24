import SwiftSyntax

extension SlicedTestBody {

    /// What `match` finds in the assertion, first as it is written, then with the test's `let`
    /// bindings put in place of their names.
    ///
    /// A law can be split over any number of lines, and at any point:
    ///
    /// ```swift
    /// #expect(decode(encode(x)) == x)
    ///
    /// let encoded = encode(x)
    /// #expect(decode(encoded) == x)
    ///
    /// let decoded = decode(encode(x))
    /// #expect(decoded == x)
    /// ```
    ///
    /// With the bindings put in, all of these are the first. So a detector states one shape, the
    /// one-line law, and is not a matcher for each way to split it. `AsymmetricAssertionDetector`
    /// reads refuted laws the same way.
    ///
    /// Only assertions that two sides are equal are read this way, and only bindings that still hold
    /// what their initializers say (`currentBindings`).
    func firstReading<Detection>(
        _ match: (AssertionInvocation) -> Detection?
    ) -> Detection? {
        guard let assertion else { return nil }
        if let asWritten = match(assertion) { return asWritten }
        guard assertion.equatedOperands != nil else { return nil }
        let bindings = LocalBindingResolver.bindings(in: currentBindings)
        guard !bindings.isEmpty else { return nil }
        for substitutions in LocalBindingResolver.leavingInputsNamed(bindings) {
            let reading = AssertionInvocation(
                kind: assertion.kind,
                arguments: assertion.arguments.map {
                    LocalBindingResolver.substituting($0, bindings: substitutions)
                },
                location: assertion.location
            )
            if let found = match(reading) { return found }
        }
        return nil
    }
}
