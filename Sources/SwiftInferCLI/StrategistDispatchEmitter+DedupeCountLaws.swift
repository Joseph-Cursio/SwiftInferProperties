import SwiftInferCore

/// #711 — #671's dedupe count laws as verify COMPANIONS of a dedupe's idempotence pass
/// (`CompanionLawOutcome`).
///
/// - **C1** every element of `value` survives alone: `f([x]).count == 1`. Fails a dedupe that
///   returns `[]`, which idempotence passes.
/// - **C2** a duplicate of everything adds nothing: `f(value + value) == f(value)` on the
///   keep-first Set route, counts only on the dictionary route (hash order). Fails a dedupe that
///   stopped deduplicating, which idempotence also passes.
///
/// The accepted stub writes both (`LiftedTestEmitter.dedupeCountLaws`), so verify checks both and
/// the two cannot disagree. Four rules keep them companions rather than a second verdict:
///
/// 1. **They run once, between idempotence's two passes** (`companionLaws(inputs:defaultPass:)`):
///    after Pass 1 printed its verdict, so they can't replace it, and before the edge pass, so a
///    boundary value that fails or crashes can't end the run before them (#753). They draw from
///    Pass 1's `defaultGenerator`, as the accepted stub does, so they need nothing from the edge
///    pass. A first version ran them inside the composer, so the edge pass ran them again on
///    boundary values (#734's second review). The cost of this order: when a companion itself
///    crashes, no edge pass runs, and the outcome says so.
/// 2. **They never `exit`.** A failure prints `VERIFY_DEFAULT_LAW_<law>_RESULT: FAIL` and the run
///    goes on, so the parser's verdict stays idempotence's. `VerifyResultParser.companionLaws`
///    reads them separately.
/// 3. **They draw from their own stream**, `companionRng`, seeded like `collisionBase`, so
///    nothing they draw moves the primary law's inputs or its replay.
/// 4. **Each law prints `_BEGIN` before it runs, and the section ends with `companionLawsEnd`.** A
///    law that begins, never reports and ends in a crash trapped, and the parser names it. A crash
///    before the end marker is a companion's, not the edge pass's, even when the law had already
///    failed: printing its values runs the subject's `description`. Either way idempotence's pass
///    stands (`VerifyResultParser.verdictSurvivingTrappedCompanion`).
extension StrategistDispatchEmitter {

    /// The section to put between `defaultPass` and the edge pass, or `nil` when the entry has no
    /// companions: only an `idempotence` entry with a route has them, composed in the direct shape
    /// that binds `applyOnce` at top level (the only shape a `[T] -> [T]` dedupe reaches).
    static func companionLaws(inputs: Inputs, defaultPass: String) -> String? {
        guard inputs.template == TemplateName.idempotence.rawValue, let body = inputs.dedupeBody,
              defaultPass.contains("let applyOnce: (") else {
            return nil
        }
        return dedupeCompanionLaws(body)
    }

    static func dedupeCompanionLaws(_ body: DedupeBody) -> String {
        let c2Mismatch = body.keepsFirst ? "doubled != once" : "doubled.count != once.count"
        return """
        // --- #711: #671's count laws, companions to idempotence: they never exit. ---
        var companionRng = Xoshiro(seed: seedTuple)
        print("VERIFY_DEFAULT_LAW_C1_BEGIN")
        var companionC1Failed = false
        for trial in 0 ..< trials where !companionC1Failed {
            let value = defaultGenerator.run(using: &companionRng)
            if let element = value.first(where: { applyOnce([$0]).count != 1 }) {
                companionC1Failed = true
                // Called before the prints: what the subject logs must not land between two markers,
                // where it would be read as part of the first one's value.
                let output = applyOnce([element])
                print("VERIFY_DEFAULT_LAW_C1_RESULT: FAIL")
                print("VERIFY_DEFAULT_LAW_C1_TRIAL: \\(trial)")
                print("VERIFY_DEFAULT_LAW_C1_INPUT: \\([element])")
                print("VERIFY_DEFAULT_LAW_C1_OUTPUT: \\(output)")
            }
        }
        if !companionC1Failed { print("VERIFY_DEFAULT_LAW_C1_RESULT: PASS") }
        print("VERIFY_DEFAULT_LAW_C2_BEGIN")
        var companionC2Failed = false
        for trial in 0 ..< trials where !companionC2Failed {
            let value = defaultGenerator.run(using: &companionRng)
            let doubled = applyOnce(value + value)
            let once = applyOnce(value)
            if \(c2Mismatch) {
                companionC2Failed = true
                print("VERIFY_DEFAULT_LAW_C2_RESULT: FAIL")
                print("VERIFY_DEFAULT_LAW_C2_TRIAL: \\(trial)")
                print("VERIFY_DEFAULT_LAW_C2_INPUT: \\(value)")
                print("VERIFY_DEFAULT_LAW_C2_OUTPUT: \\(doubled) vs \\(once)")
            }
        }
        if !companionC2Failed { print("VERIFY_DEFAULT_LAW_C2_RESULT: PASS") }
        print("\(VerifyResultParser.companionLawsEnd)")
        """
    }
}
