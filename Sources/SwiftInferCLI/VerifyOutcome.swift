/// What one verify run found. `VerifyResultParser.parse` says when each is reported.
public enum VerifyOutcome: Equatable, Sendable {
    case bothPass(defaultTrials: Int, edgeTrials: Int, edgeSampled: Int)
    case edgeCaseAdvisory(defaultTrials: Int, edge: EdgeCaseDetail)
    /// Persisted as a pass, like `.bothPass`: the edge pass can't retract the default pass's verdict.
    case edgePassTrapped(defaultTrials: Int, trap: EdgePassTrap)
    /// Persisted as a pass, for the same reason.
    case edgePassTimedOut(defaultTrials: Int, timeout: EdgePassTimeout)
    case defaultFails(DefaultFailDetail)
    case error(reason: String)

    /// Flat convenience constructor — keeps call sites ergonomic while the
    /// case itself carries a single bundled `DefaultFailDetail`. `shrink`
    /// defaults to none, so pre-v1.141 / non-shrinking emitters construct
    /// unchanged.
    public static func defaultFails(
        trial: Int,
        input: String,
        forwardResult: String,
        inverseResult: String,
        shrink: ShrinkTrace? = nil
    ) -> Self {
        .defaultFails(
            DefaultFailDetail(
                trial: trial,
                input: input,
                forwardResult: forwardResult,
                inverseResult: inverseResult,
                shrink: shrink
            )
        )
    }
}
