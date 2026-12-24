import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

// Regression coverage for the payload-bearing idempotence-witness build
// failure: the reducer emitter used to emit the bare `.select` for a
// `case select(Int)` witness (which fails to compile in `reduce(into:action:)`).
// The witness payload is now synthesized from the Action alphabet (x-curried:
// the same canned value in both applications). These are FAST string tests —
// the gap that hid the bug was that no unit test crossed "idempotence witness"
// × "payload-bearing case" (and string tests don't compile the stub).
@Suite("Idempotence witness payload synthesis")
struct IdempotenceWitnessPayloadTests {

    private let now = Date(timeIntervalSince1970: 0)

    private func tcaCandidate() -> ReducerCandidate {
        ReducerCandidate(
            location: "F.swift:1",
            enclosingTypeName: "Feature",
            functionName: "body",
            signatureShape: .inoutStateActionReturnsEffect,
            stateTypeName: "Feature.State",
            actionTypeName: "Feature.Action",
            carrierKind: .tca,
            // Non-empty constructible cases so the `.tca` validate gate passes;
            // the generator uses these, the witness synthesis uses the alphabet.
            actionCases: [
                ActionCaseInfo(name: "reset", payloadTypes: []),
                ActionCaseInfo(name: "select", payloadTypes: ["Int"]),
            ]
        )
    }

    private func idempotenceInvariant(predicate: String) -> InteractionInvariantSuggestion {
        let canonical = InteractionInvariantSuggestion.identityCanonicalInput(
            family: .idempotence,
            reducerQualifiedName: "Feature.body",
            predicate: predicate
        )
        return InteractionInvariantSuggestion(
            identity: SuggestionIdentity(canonicalInput: canonical),
            family: .idempotence,
            reducerQualifiedName: "Feature.body",
            reducerLocation: "F.swift:1",
            stateTypeName: "Feature.State",
            actionTypeName: "Feature.Action",
            predicate: predicate,
            score: 80,
            tier: .strong,
            whySuggested: [],
            whyMightBeWrong: [],
            firstSeenAt: now
        )
    }

    private func emit(
        witnessPredicate: String,
        alphabet: [ActionCaseSpec],
        seedTraces: [ActionSequenceStubEmitter.SeedTrace] = []
    ) throws -> String {
        try ActionSequenceStubEmitter.emit(ActionSequenceStubEmitter.Inputs(
            candidate: tcaCandidate(),
            userModuleName: "Feature",
            invariant: idempotenceInvariant(predicate: witnessPredicate),
            seedTraces: seedTraces,
            actionAlphabet: alphabet
        ))
    }

    @Test("Payload-bearing witness synthesizes the payload (the fix)")
    func payloadBearingWitnessSynthesized() throws {
        let alphabet = [ActionCaseSpec(name: "select", parameters: [ActionParam(label: nil, type: "Int")])]
        let source = try emit(witnessPredicate: ".select", alphabet: alphabet)
        // Applied with the canned Int and with sampled ones, never the bare (uncompilable) `.select`.
        #expect(source.contains("reduce(into: &twice, action: .select(0))"))
        #expect(source.contains("let witnessGen = Gen<Int>.int().map(Feature.Action.select)"))
        #expect(source.contains("reduce(into: &twice, action: witness)"))
        #expect(!source.contains("action: .select)"))
        // The refutation names the payload that broke it.
        #expect(source.contains("violated for \\(witness)\""))
        // A State holding a NaN equals nothing, itself included. Only a sample is excused for it, so
        // a State that always holds one still can't pass.
        #expect(source.components(separatedBy: "precondition(once != once || once == twice, ").count == 2)
        #expect(source.components(separatedBy: "precondition(once == twice, ").count == 2)
    }

    @Test("A mined trace keeps the canned value: its State may be one the sequences never reach")
    func minedTraceKeepsCannedWitness() throws {
        let source = try emit(
            witnessPredicate: ".select",
            alphabet: [ActionCaseSpec(name: "select", parameters: [ActionParam(label: nil, type: "Int")])],
            seedTraces: [.init(initialState: "Feature.State(items: [1])", actions: ["reset"])]
        )
        let loops = source.components(separatedBy: "for sequenceIndex in")
        #expect(loops.count == 2)
        #expect(loops[0].contains("reduce(into: &twice, action: .select(0))"))
        #expect(!loops[0].contains("for witness in"))
        #expect(loops[1].contains("for witness in witnesses {"))
    }

    @Test("Sampling leaves the action sequences alone: its draws come from another generator state")
    func samplingLeavesSequencesAlone() throws {
        let alphabet = [ActionCaseSpec(name: "select", parameters: [ActionParam(label: nil, type: "Int")])]
        let source = try emit(witnessPredicate: ".select", alphabet: alphabet)
        #expect(source.contains("witnessGen.run(using: &witnessRNG)"))
        #expect(source.components(separatedBy: "using: &rng)").count == 2)
    }

    @Test("A canned String keeps the message a single string literal")
    func stringPayloadIsEscapedInMessage() throws {
        let source = try emit(
            witnessPredicate: ".rename",
            alphabet: [ActionCaseSpec(name: "rename", parameters: [ActionParam(label: nil, type: "String")])]
        )
        #expect(source.contains(#"action: .rename(""))"#))
        #expect(source.contains(#"violated for .rename(\"\")")"#))
    }

    @Test("Labeled payload keeps the label in the synthesized witness")
    func labeledPayloadWitness() throws {
        let param = ActionParam(label: "value", type: "Int")
        let alphabet = [ActionCaseSpec(name: "setColor", parameters: [param])]
        let source = try emit(witnessPredicate: ".setColor", alphabet: alphabet)
        #expect(source.contains("action: .setColor(value: 0)"))
    }

    @Test("Payload-free witness is emitted bare (unchanged)")
    func payloadFreeWitnessUnchanged() throws {
        let source = try emit(
            witnessPredicate: ".reset",
            alphabet: [ActionCaseSpec(name: "reset", parameters: [])]
        )
        #expect(source.contains("action: .reset)"))
        #expect(!source.contains("witness"))
    }

    @Test("Non-defaultable payload falls back to the bare predicate (no regression)")
    func nonDefaultablePayloadFallback() throws {
        let param = ActionParam(label: nil, type: "Color")
        let alphabet = [ActionCaseSpec(name: "paint", parameters: [param])]
        let source = try emit(witnessPredicate: ".paint", alphabet: alphabet)
        // Color isn't defaultable → unchanged bare `.paint` (build fails →
        // coverage-pending; the pre-build gate normally skips it first).
        #expect(source.contains("action: .paint)"))
    }

    @Test("Empty alphabet leaves the witness bare (no regression for callers without an alphabet)")
    func emptyAlphabetFallback() throws {
        let source = try emit(witnessPredicate: ".select", alphabet: [])
        #expect(source.contains("action: .select)"))
        #expect(!source.contains("for witness in"))
    }
}
