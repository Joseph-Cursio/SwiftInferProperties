import SwiftInferCore

/// The **state-machine** law: `up ∘ down == id`, and an invariant that survives any action sequence.
///
/// The catalogue's function templates all relate *values*: `f(x)`, `g(f(x))`, `combine(a, b)`. A view
/// model's moves relate nothing — `navigateToFolder(_:)` and `navigateUp()` both return `Void`. What
/// they have in common is the state they mutate, and the property lives there:
///
///     navigate into a folder, then up ⇒ you are exactly where you began
///     and after ANY sequence of moves, `currentPath` still ends in a separator
///
/// The second law is the one worth having, and the one an example test never writes. A round-trip
/// checked on `/a/` → `/a/b/` → `/a/` passes. The invariant checked over a *generated* sequence of
/// fifty moves is what finds the state you never thought to construct.
public enum StateMachineTemplate {

    /// The `state-machine` suggestion for `pair`, or `nil` when the template does not apply.
    public static func suggest(for pair: InverseMutatorPair) -> Suggestion? {
        ConstraintRunner.suggest(constraint: makeConstraint(), subject: pair)
    }

    /// The `state-machine` template as a constraint: applicability, signals, evidence and identity.
    public static func makeConstraint() -> Constraint<InverseMutatorPair> {
        Constraint<InverseMutatorPair>(
            templateName: "state-machine",
            appliesTo: { _ in true },
            signals: { pair in
                [
                    Signal(
                        kind: .inverseMutatorPair,
                        weight: 35,
                        detail: "`\(pair.forward.name)` and `\(pair.backward.name)` move the same "
                            + "state in opposite directions (\(pair.convention.rawValue)) — they owe "
                            + "`\(pair.backward.name) ∘ \(pair.forward.name) == id`"
                    ),
                ]
            },
            evidence: { pair in [pair.forward.inferenceEvidence, pair.backward.inferenceEvidence] },
            identity: { pair in
                SuggestionIdentity(
                    // GRDB's `Database` declares three add/remove pairs — transactionObserver,
                    // function, collation — all spelled bare `add`/`remove`, and all three landed
                    // on one key and were reported as corroboration (#490).
                    canonicalInput: "state-machine|"
                        + IdempotenceTemplate.canonicalSignature(of: pair.forward) + "|"
                        + IdempotenceTemplate.canonicalSignature(of: pair.backward)
                )
            },
            carrier: { $0.forward.containingTypeName },
            carrierType: { $0.forward.containingTypeName },
            caveats: { pair in Self.makeCaveats(for: pair) }
        )
    }

    /// Worded in the pair's own functions. The advice prints on every subject, so an example drawn from
    /// one of them (`currentPath`, "the root") reads as a claim about a type that has neither (#767).
    static func makeCaveats(for pair: InverseMutatorPair) -> [String] {
        let forward = "`\(pair.forward.inferenceDisplayName)`"
        let backward = "`\(pair.backward.inferenceDisplayName)`"
        return [
            "THE ROUND TRIP is the obvious law — call \(forward), then \(backward), and the state is "
                + "unchanged — and it is the weaker of the two. It rejects a \(backward) that undoes "
                + "too much, or too little.",
            "THE INVARIANT IS THE ONE WORTH HAVING: state a predicate that must hold in EVERY "
                + "reachable state (a relation between stored properties, or a bound one of them never "
                + "crosses), then check it after every step of a GENERATED sequence of \(forward) and "
                + "\(backward) calls. A round-trip test checked by hand on one input passes; the "
                + "invariant over fifty random moves is what reaches the state you would never have "
                + "thought to construct.",
            "MIND THE PRECONDITION. \(backward) with nothing to undo is either a no-op or an error, and "
                + "which one it is must be *decided* rather than discovered: a sequence generator that "
                + "can propose an illegal move needs a guard, or the property fails on the harness "
                + "rather than on the code.",
            "This law does not need the moves to be pure — they may do I/O. It "
                + "quantifies over the STATE they leave behind, so fake the I/O and assert on the "
                + "state; that is what makes an impure type property-testable at all.",
        ]
    }
}
