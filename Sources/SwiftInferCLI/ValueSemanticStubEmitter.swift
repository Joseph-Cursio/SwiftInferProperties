import SwiftInferCore

/// PROTOTYPE — emits a standalone verifier that checks a recognized
/// value-semantics candidate via the kit's copy-mutate-compare law. The
/// candidate's corpus lives in its OWN packaged module (path dependency); the
/// verifier `import`s it + `PropertyLawKit`, **retroactively conforms** the
/// imported type to `ValueSemantic` (so the corpus module stays
/// dependency-free), and calls `checkValueSemanticPropertyLaws`.
///
/// The `ValueSemantic` conformance is *derived from discovery*: each payload-free
/// method in the candidate's mutation surface becomes a `Mutation` case, and
/// `apply` dispatches to it (`target.<method>()`), as does one whose parameters
/// all have literal defaults (`target.<method>(strict: false)`). `makeProbe()` is `Type()`
/// (the constructibility assumption; a zero-arg init).
///
/// **Gates (`inputs(for:moduleName:)` returns nil):** a non-`Equatable`
/// candidate (the kit harness compares with `==`) or one with no mutation
/// method to call without generating a value. Payload-bearing mutations are deferred —
/// the value-generation slice, mirroring the MVVM / `.tca` constructible subset.
///
/// Emits the same `VERIFY_*` marker contract as the algebraic / MVVM stubs
/// (`exit(1)` on FAIL) so `VerifyResultParser` consumes it unchanged. The kit
/// throws `PropertyLawViolation` on a leak → the `catch` emits FAIL, carrying
/// the kit's already-shrunk minimal counterexample in `VERIFY_DEFAULT_INPUT`.
public enum ValueSemanticStubEmitter {

    public struct Inputs: Equatable, Sendable {
        /// The struct being verified (imported from `moduleName`).
        public let typeName: String
        /// The names of the mutation methods to call → the `Mutation` alphabet.
        public let mutationMethods: [String]
        /// The module the verifier imports the type from.
        public let moduleName: String
        /// `@testable import` (5b path-dependency mode) so the retroactive
        /// conformance reaches `internal` types; plain `import` (5a
        /// self-contained mode) for `public` types.
        public let testable: Bool
        /// The calls of the methods that take arguments, by name (`trim(to: 0)`): each passes its defaults.
        public let defaultedCalls: [String: String]

        public init(
            typeName: String,
            mutationMethods: [String],
            moduleName: String,
            testable: Bool = false,
            defaultedCalls: [String: String] = [:]
        ) {
            self.typeName = typeName
            self.mutationMethods = mutationMethods
            self.moduleName = moduleName
            self.testable = testable
            self.defaultedCalls = defaultedCalls
        }
    }

    /// Build inputs from a discovered candidate, or `nil` when the candidate
    /// isn't verify-ready (non-Equatable, or no mutation method to call).
    public static func inputs(
        for candidate: ValueSemanticCandidate,
        moduleName: String,
        testable: Bool = false,
        passingDefaults: Bool = true
    ) -> Inputs? {
        guard candidate.equatability == .equatable else { return nil }
        let calls = candidate.mutationSurface.calls(passingDefaults: passingDefaults)
        guard !calls.isEmpty else { return nil }
        return Inputs(
            typeName: candidate.typeName,
            mutationMethods: calls.map(\.name),
            moduleName: moduleName,
            testable: testable,
            defaultedCalls: calls.defaultedCalls
        )
    }

    /// The standalone `ValueSemantic` copy-mutate-compare verifier `main.swift` for `inputs`.
    public static func emit(_ inputs: Inputs) -> String {
        let cases = inputs.mutationMethods
            .map { "        case \($0)" }
            .joined(separator: "\n")
        let applyArms = inputs.mutationMethods
            .map { "        case .\($0): target.\(inputs.defaultedCalls[$0] ?? "\($0)()")" }
            .joined(separator: "\n")
        return """
        // PROTOTYPE — auto-generated ValueSemantic verifier. DO NOT EDIT.
        // Type: \(inputs.typeName)  (module: \(inputs.moduleName))
        import Foundation
        import PropertyLawKit
        \(inputs.testable ? "@testable " : "")import \(inputs.moduleName)

        // Retroactive conformance lives in the verifier (not the corpus module),
        // so the packaged corpus stays dependency-free.
        extension \(inputs.typeName): @retroactive ValueSemantic {
            public static func makeProbe() -> Self { \(inputs.typeName)() }
            public enum Mutation: CaseIterable, Sendable {
        \(cases)
            }
            public static func apply(_ mutation: Mutation, to target: inout Self) {
                switch mutation {
        \(applyArms)
                }
            }
        }

        do {
            _ = try await checkValueSemanticPropertyLaws(for: \(inputs.typeName).self)
            print("VERIFY_DEFAULT_RESULT: PASS")
            print("VERIFY_DEFAULT_TRIALS: 1")
            print("VERIFY_EDGE_RESULT: PASS")
            print("VERIFY_EDGE_TRIALS: 0")
            print("VERIFY_EDGE_SAMPLED: 0")
            exit(0)
        } catch let violation as PropertyLawViolation {
            // Surface the kit's already-shrunk minimal counterexample (e.g.
            // "copy, then apply [addOne]"), not the law-summary description.
            let repro = violation.results.compactMap(\\.counterexample).first ?? "\\(violation)"
            print("VERIFY_DEFAULT_RESULT: FAIL")
            print("VERIFY_DEFAULT_TRIAL: 0")
            print("VERIFY_DEFAULT_INPUT: \\(repro)")
            exit(1)
        } catch {
            print("VERIFY_DEFAULT_RESULT: FAIL")
            print("VERIFY_DEFAULT_TRIAL: 0")
            print("VERIFY_DEFAULT_INPUT: \\(error)")
            exit(1)
        }
        """
    }
}

extension [MutationMethod] {

    /// The methods a verifier calls, in order and once each: a name can't be two `Mutation` cases.
    /// `passingDefaults` is whether to call the ones that take their defaults as arguments.
    func calls(passingDefaults: Bool) -> [MutationMethod] {
        var seen: Set<String> = []
        return filter { method in
            method.arguments != nil && (passingDefaults || method.parameterCount == 0)
        }
        .filter { seen.insert($0.name).inserted }
    }

    /// The call of each method that takes arguments, by name.
    var defaultedCalls: [String: String] {
        reduce(into: [:]) { result, method in
            guard let arguments = method.arguments, !arguments.isEmpty else { return }
            result[method.name] = "\(method.name)(\(arguments.map(\.typedText).joined(separator: ", ")))"
        }
    }
}
