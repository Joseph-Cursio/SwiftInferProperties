import SwiftInferCore

extension TestLifter {

    /// What the detectors read in one test.
    struct Detections: Equatable {
        /// The laws the test states.
        var lifted: [LiftedSuggestion] = []
        /// The laws the test refutes.
        var counterSignals: [LiftedCounterSignal] = []
    }

    /// Run every detector over one test.
    ///
    /// The detectors match calls, and a `try` hides the call after it, so it is dropped here, once,
    /// before any of them looks (`SlicedTestBody.droppingTry()`).
    static func detections(in slice: SlicedTestBody, origin: LiftedOrigin) -> Detections {
        guard slice.assertion != nil else { return Detections() }
        let withoutTry = slice.droppingTry()
        return Detections(
            lifted: statedLaws(in: withoutTry, origin: origin),
            counterSignals: refutedLaws(in: slice, withoutTry: withoutTry).map { detection in
                counterSignal(from: detection, slice: slice, origin: origin)
            }
        )
    }

    /// One pass per positive detector. All but the last corroborate a law the catalogue can also state
    /// from signatures; `AssertReferenceEquivalenceDetector` reaches one that exists only because a
    /// person wrote it down in a test.
    private static func statedLaws(in slice: SlicedTestBody, origin: LiftedOrigin) -> [LiftedSuggestion] {
        AssertAfterTransformDetector.detect(in: slice)
            .map { LiftedSuggestion.roundTrip(from: $0, origin: origin) }
            + AssertAfterDoubleApplyDetector.detect(in: slice)
            .map { LiftedSuggestion.idempotence(from: $0, origin: origin) }
            + AssertSymmetryDetector.detect(in: slice)
            .map { LiftedSuggestion.commutativity(from: $0, origin: origin) }
            + AssertOrderingPreservedDetector.detect(in: slice)
            .map { LiftedSuggestion.monotonicity(from: $0, origin: origin) }
            + AssertCountChangeDetector.detect(in: slice)
            .map { LiftedSuggestion.countInvariance(from: $0, origin: origin) }
            + AssertReduceEquivalenceDetector.detect(in: slice)
            .map { LiftedSuggestion.reduceEquivalence(from: $0, origin: origin) }
            + AssertReferenceEquivalenceDetector.detect(in: slice)
            .map { LiftedSuggestion.referenceEquivalence(from: $0, origin: origin) }
    }

    /// The laws the test refutes, read as written and then without `try`.
    ///
    /// Reading both ways is what keeps a refutation that was heard before. The negative detector
    /// replaces a name bound to a call with that call (`LocalBindingResolver`), and needs the law's
    /// input to stay a name. Dropping the `try` from `let value = try load()` makes `value` a name
    /// bound to a call, so `XCTAssertNotEqual(decode(encode(value)), value)` stopped matching.
    private static func refutedLaws(
        in slice: SlicedTestBody,
        withoutTry: SlicedTestBody
    ) -> [DetectedAsymmetricAssertion] {
        let asWritten = AsymmetricAssertionDetector.detect(in: slice)
        return asWritten + AsymmetricAssertionDetector.detect(in: withoutTry)
            .filter { !asWritten.contains($0) }
    }

    /// Lift a `DetectedAsymmetricAssertion` into a
    /// `LiftedCounterSignal` carrying the source location of the
    /// triggering assertion + the originating test method's origin.
    /// One arm per positive pattern; sourceLocation is taken from the
    /// slice's terminal assertion (`slice.assertion?.location`) which
    /// is the negative-form assertion the detector matched on.
    private static func counterSignal(
        from detection: DetectedAsymmetricAssertion,
        slice: SlicedTestBody,
        origin: LiftedOrigin
    ) -> LiftedCounterSignal {
        let location = slice.assertion?.location
            ?? SourceLocation(file: origin.sourceLocation.file, line: 0, column: 0)
        switch detection {
        case let .roundTrip(forwardCallee, backwardCallee):
            return .roundTrip(
                forwardCallee: forwardCallee,
                backwardCallee: backwardCallee,
                sourceLocation: location,
                origin: origin
            )

        case .idempotence(let calleeName):
            return .idempotence(
                calleeName: calleeName,
                sourceLocation: location,
                origin: origin
            )

        case .commutativity(let calleeName):
            return .commutativity(
                calleeName: calleeName,
                sourceLocation: location,
                origin: origin
            )

        case .monotonicity(let calleeName):
            return .monotonicity(
                calleeName: calleeName,
                sourceLocation: location,
                origin: origin
            )

        case .countInvariance(let calleeName):
            return .countInvariance(
                calleeName: calleeName,
                sourceLocation: location,
                origin: origin
            )

        case .reduceEquivalence(let opCalleeName):
            return .reduceEquivalence(
                opCalleeName: opCalleeName,
                sourceLocation: location,
                origin: origin
            )
        }
    }
}
