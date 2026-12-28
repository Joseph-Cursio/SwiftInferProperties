@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// Mutations whose parameters all have defaults are called with those defaults written out (#762).
struct DefaultedMutationTests {

    private let location = SourceLocation(file: "F.swift", line: 1, column: 1)

    /// The calls the value-semantics verifier makes on `Buffer`, given its `methods`.
    private func calls(_ methods: String) throws -> [String] {
        let source = """
        final class Box {}
        struct Buffer: Equatable {
            var storage: Box
            \(methods)
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Buffer.swift")
        let candidates = ValueSemanticDiscoverer.discover(typeDecls: corpus.typeDecls, functions: corpus.summaries)
        return try #require(candidates.first).mutationSurface.calls(passingDefaults: true)
            .map { "\($0.name)(\($0.arguments ?? "?"))" }
    }

    @Test(arguments: [
        ("strict: Bool = false", "strict: false"),
        ("to name: String = \"b\", _ more: [Int] = []", "to: \"b\", []"),
        ("limit: Int? = nil, map: [String: Int] = [:]", "limit: nil, map: [:]"),
        // Alone, the literal would be an `Int`, a `Double`, a `String` or an array.
        ("by: Double = 1", "by: 1 as Double"),
        ("by: CGFloat = -0.5", "by: -0.5 as CGFloat"),
        ("tag: Tag = \"a\"", "tag: \"a\" as Tag"),
        ("ids: Set<Int> = []", "ids: [] as Set<Int>"),
    ])
    func passesLiteralDefaults(parameters: String, arguments: String) throws {
        #expect(try calls("mutating func change(\(parameters)) {}") == ["change(\(arguments))"])
    }

    @Test(arguments: [
        "mutating func load(_ value: Int, times: Int = 1) {}",
        // Not literals.
        "mutating func load(at date: Date = Date()) {}",
        "mutating func load(mode: Mode = .fast) {}",
        "mutating func load(ids: [Int] = [1]) {}",
        // A closure property or an inherited method would take the call too.
        "mutating func load(_ count: Int = 1) {}",
        // Not a whole statement.
        "mutating func load(force: Bool = false) throws {}",
        "mutating func load(force: Bool = false) async {}",
        "@MainActor mutating func load(force: Bool = false) {}",
        "mutating func load<T>(item: T? = nil) {}",
        "mutating func load(item: (some Tag)? = nil) {}",
    ])
    func leavesOutTheRest(method: String) throws {
        #expect(try calls("mutating func reset() {}\n\(method)") == ["reset()"])
    }

    @Test
    func aMethodWithNoParametersComesFirst() throws {
        #expect(try calls("mutating func load(force: Bool = false) {}; mutating func load() {}") == ["load()"])
    }

    @Test
    func everyVerifierPassesTheDefaultUnlessToldNotTo() throws {
        let surface = [
            MutationMethod(name: "normalize", isMutating: false, parameterCount: 1, arguments: "strict: false"),
            MutationMethod(name: "reset", isMutating: false, parameterCount: 0),
        ]
        let copy = DefensiveCopyCandidate(
            typeName: "Node", location: location, copyMethodName: "copy", mutationSurface: surface,
            equatability: .equatable
        )
        let identity = StableIdentityCandidate(typeName: "Node", location: location, mutationSurface: surface)
        let value = ValueSemanticCandidate(
            typeName: "Node", location: location,
            referenceBackedMembers: [ReferenceBackedMember(name: "box", typeName: "Box", kind: .corpusReference)],
            mutationSurface: surface, equatability: .equatable
        )
        for passing in [true, false] {
            let stubs = [
                DefensiveCopyStubEmitter.inputs(for: copy, moduleName: "M", passingDefaults: passing)
                    .map(DefensiveCopyStubEmitter.emit),
                StableIdentityStubEmitter.inputs(for: identity, moduleName: "M", passingDefaults: passing)
                    .map(StableIdentityStubEmitter.emit),
                ValueSemanticStubEmitter.inputs(for: value, moduleName: "M", passingDefaults: passing)
                    .map(ValueSemanticStubEmitter.emit),
            ]
            for emitted in stubs {
                let stub = try #require(emitted)
                #expect(stub.contains("case .normalize: target.normalize(strict: false)\n") == passing)
                #expect(stub.contains("normalize") == passing)
                #expect(stub.contains("case .reset: target.reset()\n"))
            }
        }
    }

    // MARK: - Verdicts

    /// The result for a type with these methods, when each stub measures as `measure` says, and how
    /// many were measured. A stub is its calls.
    private func result(
        _ surface: [MutationMethod],
        measure: (String) -> ValueSemanticVerifyResult.Status
    ) -> (result: ValueSemanticVerifyResult, measured: Int) {
        let job = ValueSemanticVerifier.job("Log", at: location, surface: surface, gateReason: nil) { passing in
            let calls = surface.calls(passingDefaults: passing).map(\.name)
            return calls.isEmpty ? nil : calls.joined(separator: ",")
        }
        var measured = 0
        let result = ValueSemanticVerifier.classify(job) { stub in
            measured += 1
            return measure(stub)
        }
        return (result, measured)
    }

    private let append = MutationMethod(name: "append", isMutating: true, parameterCount: 1, arguments: "more: []")
    private let reset = MutationMethod(name: "reset", isMutating: true, parameterCount: 0)

    /// A default can do nothing (`append(more: [])`), so the verdict says what it rests on.
    @Test(arguments: [ValueSemanticVerifyResult.Status.verifiedSafe, .confirmedLeak(repro: "copy, then append")])
    func aVerdictNamesTheCallsMadeWithDefaults(status: ValueSemanticVerifyResult.Status) {
        let (found, measured) = result([append, reset]) { _ in status }
        #expect(found.status == status)
        #expect(measured == 1)
        let report = ValueSemanticVerifyReport.render(results: [found], moduleName: "M")
        #expect(report.contains("Log — with default arguments only: `append(more: [])`\n"), "\(report)")
        // Nothing to say without such a call.
        #expect(result([reset]) { _ in status }.result.note == nil)
    }

    /// `private`, `@_spi` or an actor can stop such a call from compiling, and an empty value can make it
    /// trap. The type keeps the verdict it has without the call.
    @Test(arguments: [ValueSemanticVerifyResult.Status.buildFailed(detail: "private"), .error(reason: "trapped")])
    func aFailingCallDoesNotCostTheVerdict(failure: ValueSemanticVerifyResult.Status) {
        let leak = ValueSemanticVerifyResult.Status.confirmedLeak(repro: "copy, then reset")
        let (found, measured) = result([append, reset]) { $0.contains("append") ? failure : leak }
        #expect(found.status == leak)
        #expect(found.note == "left out, because the check failed with them: `append(more: [])`")
        #expect(measured == 2)
        // With no other call, the type can't be verified.
        guard case .notVerifiable(let reason) = result([append], measure: { _ in failure }).result.status else {
            Issue.record("expected not verifiable")
            return
        }
        #expect(reason.hasPrefix("the check failed with its only mutation calls, `append(more: [])`: "))
        // A type without such calls is measured once.
        #expect(result([reset]) { _ in failure }.measured == 1)
    }

    // MARK: - Reducers

    /// The stub runs the function that declares `log`, and every report says so.
    @Test
    func aReducerIsCalledWithItsDefaults() throws {
        func candidate(_ source: String) throws -> ReducerCandidate {
            try #require(ReducerDiscoverer.discover(source: source, file: "F.swift").first)
        }
        let pure = try candidate(
            "enum App { static func reduce(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s } }"
        )
        #expect(ActionSequenceStubEmitter.makeReducerCall(pure) == "({ App.reduce($0, $1, log: false) })")
        let mutating = try candidate(
            "func reduce(_ s: inout AppState, _ a: AppAction, log: Bool = false) async {}"
        )
        #expect(ActionSequenceStubEmitter.makeReducerCall(mutating) == "({ await reduce(&$0, $1, log: false) })")
        let plain = try candidate("func reduce(_ s: AppState, _ a: AppAction) -> AppState { s }")
        #expect(ActionSequenceStubEmitter.makeReducerCall(plain) == "reduce")

        let stub = try ActionSequenceStubEmitter.emit(
            .init(candidate: pure, userModuleName: "M")
        )
        #expect(stub.contains("// Signature: state-action-returns-state, called with `log: false`"))
        #expect(stub.contains("state = ({ App.reduce($0, $1, log: false) })(state, action)"))
    }

    /// Finding more functions must not make a pin ambiguous, or needed, that wasn't.
    @Test
    func aTwoParameterReducerIsChosenBeforeADefaultedOne() throws {
        let candidates = ReducerDiscoverer.discover(source: """
        enum App { static func reduce(_ s: AppState, _ a: AppAction) -> AppState { s } }
        func reduce(_ s: SubState, _ a: SubAction, log: Bool = false) -> SubState { s }
        enum Sub { static func step(_ s: SubState, _ a: SubAction, log: Bool = false) -> SubState { s } }
        """, file: "F.swift")
        #expect(candidates.count == 3)
        for pin in [nil, "reduce", "App.reduce"] {
            let chosen = try VerifyInteractionPipeline.resolveCandidate(candidates: candidates, pinRaw: pin)
            #expect(chosen.qualifiedName == "App.reduce")
        }
        let pinned = try VerifyInteractionPipeline.resolveCandidate(candidates: candidates, pinRaw: "Sub.step")
        #expect(pinned.defaultedArguments == ["log: false"])
    }
}
