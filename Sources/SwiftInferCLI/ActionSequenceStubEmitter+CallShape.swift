import SwiftInferCore

// The per-carrier / per-signature-shape reducer-CALL emission, extracted from
// ActionSequenceStubEmitter.swift to keep that file under SwiftLint's
// file_length cap. `makeApplyStep` is the loop-step call; the post-loop
// idempotence double-apply lives in `+FamilyChecks`.
extension ActionSequenceStubEmitter {

    /// `<EnclosingType>.<functionName>` if the candidate has an
    /// enclosing type; just `<functionName>` for free functions.
    /// M3.0 assumes static-call posture for methods — instance-method
    /// dispatch (`<Type>().<functionName>(...)`) is deferred.
    ///
    /// A reducer with labels or defaulted parameters becomes a closure over the two values every call site
    /// passes: `({ App.reduce(into: &$0, $1, log: false) })`. So does a ReSwift one, to give its State a type:
    /// without it, an overload that takes a non-optional State would run instead.
    static func makeReducerCall(_ candidate: ReducerCandidate) -> String {
        let function = candidate.spelled.type.map { "\($0).\(candidate.functionName)" } ?? candidate.functionName
        let isReSwift = candidate.carrierKind == .reSwift
        let isPlain = candidate.leadingLabels.isEmpty && candidate.defaultedArguments.isEmpty
        guard isReSwift || !isPlain else { return function }
        let isInout = [.inoutStateActionReturnsVoid, .inoutStateActionReturnsEffect].contains(candidate.signatureShape)
        let second = isReSwift ? "$1 as \(candidate.spelled.state)?" : "$1"
        let labels = candidate.leadingLabels.isEmpty ? ["_", "_"] : candidate.leadingLabels
        let values = zip([isInout ? "&$0" : "$0", second], labels).map(DefaultArgument.argument)
        let arguments = (values + candidate.defaultedArguments.map(\.typedText)).joined(separator: ", ")
        return "({ \(candidate.isAsync ? "await " : "")\(function)(\(arguments)) })"
    }

    /// One iteration of the action-application loop. Returns the statement(s)
    /// that mutate `state` for the given carrier + signature shape:
    ///   - `.tca` — instance-relative `reducer.reduce(into:&state, action:)`.
    ///   - `.mobius` — `update(state, action) -> Next<Model, Effect>`; the new
    ///     model is `next.model` (nil = `.noChange` → keep state).
    ///   - ReSwift (`actionFirst`) — `reducer(action, state)` (reversed args).
    ///   - else — the canonical shape-based call.
    /// Effect-bearing shapes (M8.A) discard the returned effect (PRD §16 #1).
    /// Returned as an array so the assembler appends each line at the caller's
    /// indent depth. `isAsync` (workplan Phase 4, reducer-path slice) prefixes
    /// the reducer call with `await` — the verifier `main()` is emitted
    /// `async` in lockstep; sync candidates emit byte-identical output. The
    /// `.tca` arm stays sync-only: TCA closure candidates never carry the
    /// flag (`Reduce` bodies have no effect specifiers to match).
    static func makeApplyStep(
        shape: ReducerSignatureShape,
        reducerCall: String,
        isTCA: Bool = false,
        actionFirst: Bool = false,
        isMobius: Bool = false,
        isAsync: Bool = false
    ) -> [String] {
        let awaitPrefix = isAsync ? "await " : ""
        if isTCA {
            return ["_ = reducer.reduce(into: &state, action: action)"]
        }
        if isMobius {
            return [
                "let next = \(awaitPrefix)\(reducerCall)(state, action)",
                "if let mobiusModel = next.model { state = mobiusModel }",
            ]
        }
        switch shape {
        case .stateActionReturnsState:
            return ["state = \(awaitPrefix)\(reducerCall)(\(orderedArgs("state", "action", actionFirst: actionFirst)))"]

        case .inoutStateActionReturnsVoid:
            return ["\(awaitPrefix)\(reducerCall)(&state, action)"]

        case .stateActionReturnsStateAndEffect:
            return [
                "let (newState, _) = \(awaitPrefix)\(reducerCall)(state, action)",
                "state = newState",
            ]

        case .inoutStateActionReturnsEffect:
            return ["_ = \(awaitPrefix)\(reducerCall)(&state, action)"]
        }
    }
}
