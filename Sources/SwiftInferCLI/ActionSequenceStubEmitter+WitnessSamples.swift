import SwiftInferCore

// Which payloads an idempotence run applies twice. One canned value isn't enough: `.selectTag("")`
// twice changes nothing even when the reducer appends its payload.

extension ActionSequenceStubEmitter {

    /// How many sampled payloads the check applies twice, beside the canned one. Every sequence
    /// tries them all, so this multiplies the reducer calls of the check.
    static let witnessSampleCount = 32

    /// The stub's name for the payload being applied twice.
    static let sampledWitness = "witness"

    /// The generator for the witness's own payload, or `nil` when the check has nothing to sample:
    /// another family, a payload-free witness, a payload that isn't one raw value, or no canned
    /// value to check first.
    ///
    /// Only for `.tca`, where the action sequence already sends these same payloads, so sampling
    /// can't be the first to hand the reducer a value it traps on. For the same reason a mined
    /// trace, which starts from a State the sequences may never reach, keeps the canned value.
    /// Other reducers draw from `allCases`; a payload there counts as partly tried
    /// (`ActionCoverage.init(of:family:alphabet:)`), and so does a payload with no raw generator,
    /// which `.tca` excludes.
    static func witnessGenerator(_ inputs: Inputs) -> String? {
        let candidate = inputs.candidate
        guard let invariant = inputs.invariant, invariant.family == .idempotence,
              candidate.carrierKind == .tca, invariant.predicate.hasPrefix("."),
              let witness = candidate.actionCases.first(where: { ".\($0.name)" == invariant.predicate }),
              let raw = rawGenerator(for: witness),
              idempotenceWitnessExpression(inputs) != invariant.predicate else { return nil }
        return "\(raw).map(\(candidate.actionTypeName).\(witness.name))"
    }

    /// The `let witnesses = …` lines (8-space base indent), or none when nothing is sampled.
    ///
    /// They are drawn once, before any sequence, from their own generator state: the action
    /// sequences stay the ones they were, and a single-sequence replay sees the same payloads.
    static func witnessSampleLines(_ inputs: Inputs) -> [String] {
        guard let generator = witnessGenerator(inputs) else { return [] }
        let action = inputs.candidate.actionTypeName
        return [
            "        var witnessRNG = Xoshiro(seed: (\(seedTuple(for: inputs.candidate))))",
            "        let witnessGen = \(generator)",
            "        var witnesses: [\(action)] = []",
            "        for _ in 0..<\(witnessSampleCount) { witnesses.append(witnessGen.run(using: &witnessRNG)) }",
        ]
    }

    /// `check` on the canned payload, then on each of `witnesses` when they are sampled. The canned
    /// one stays: a sample rarely draws `0`, and its check has no exemption for a State holding a NaN.
    static func overWitnesses(_ inputs: Inputs, check: (String?) -> [String]) -> [String] {
        let canned = check(idempotenceWitnessExpression(inputs))
        guard witnessGenerator(inputs) != nil else { return canned }
        return canned + ["for \(sampledWitness) in witnesses {"] + check(sampledWitness).map { "    \($0)" } + ["}"]
    }
}
