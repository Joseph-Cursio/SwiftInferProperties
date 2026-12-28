@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// Mutations whose parameters all have defaults are called with those defaults written out (#762).
struct DefaultedMutationTests {

    private let location = SourceLocation(file: "F.swift", line: 1, column: 1)

    /// The methods the value-semantics verifier calls on `Buffer`, given its `methods`, as it calls them.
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
            .map { "\($0.name)(\(($0.arguments ?? []).map(\.typedText).joined(separator: ", ")))" }
    }

    @Test(arguments: [
        ("strict: Bool = false, times: Int = -2", "strict: false, times: -2"),
        // Alone, the literal would have another type, or none, and could pick an inherited overload.
        ("to name: String = \"b\", _ more: [Int] = []", "to: \"b\", [] as [Int]"),
        ("limit: Any? = nil, map: [String: Int] = [:]", "limit: nil as Any?, map: [:] as [String: Int]"),
        ("by: Double = 1", "by: 1 as Double"),
        ("by: CGFloat = -0.5", "by: -0.5 as CGFloat"),
        ("tag: Tag = \"a\"", "tag: \"a\" as Tag"),
        ("name: String! = nil", "name: nil as String?"),
        // Names that only the declaration can leave unqualified.
        ("mode: Mode? = nil", "mode: nil as Buffer.Mode?"),
        ("modes: [Mode.Kind: Int] = [:]", "modes: [:] as [Buffer.Mode.Kind: Int]"),
        ("other: Self? = nil", "other: nil as Buffer?"),
        // Not the standard `Bool`.
        ("on: Bool = false", "on: false"), ("on: Flag = false", "on: false as Buffer.Flag"),
    ])
    func passesLiteralDefaults(parameters: String, call: String) throws {
        let types = "enum Mode { enum Kind {} }; typealias Flag = Bool"
        #expect(try calls("\(types); mutating func change(\(parameters)) {}") == ["change(\(call))"])
    }

    @Test
    func aNestedTypeIsSpelledFromTheTopLevel() throws {
        let corpus = FunctionScanner.scanCorpus(source: """
        enum Outer {
            typealias Step = Double
            struct Buffer { enum Mode {}; func trim(by: Step = 1, mode: Mode? = nil, other: Buffer? = nil) {} }
        }
        extension Outer.Buffer { typealias Size = Int; func grow(by: Size = 1) {} }
        """, file: "F.swift")
        let values = corpus.summaries.flatMap(\.parameters).map(\.defaultArgument?.typed)
        #expect(values == [
            "1 as Outer.Step", "nil as Outer.Buffer.Mode?", "nil as Outer.Buffer?", "1 as Outer.Buffer.Size",
        ])
    }

    @Test(arguments: [
        "mutating func load(_ value: Int, times: Int = 1) {}",
        // Not literals.
        "mutating func load(at date: Date = Date()) {}",
        "mutating func load(mode: Mode = .fast) {}",
        "mutating func load(ids: [Int] = [1]) {}",
        // Nothing names the parameter.
        "mutating func load(_ count: Int = 1) {}",
        // Not a whole statement.
        "mutating func load(force: Bool = false) throws {}",
        "mutating func load(force: Bool = false) async {}",
        "@MainActor mutating func load(force: Bool = false) {}",
        // `load.callAsFunction(by:)` would take the call.
        "var load: Loader; mutating func load(by: Int = 1) {}",
        "var load: Loader { Loader() }; mutating func load(by: Int = 1) {}",
        "mutating func load<T>(item: T? = nil) {}",
        "mutating func load(item: (some Tag)? = nil) {}",
        "mutating func load(item: @autoclosure () -> Bool = false) {}",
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
        let strict = DefaultArgument(label: "strict", literal: "false")
        let surface = [
            MutationMethod(name: "normalize", isMutating: false, parameterCount: 1, arguments: [strict]),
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

    private let append = MutationMethod(
        name: "append", isMutating: true, parameterCount: 1,
        arguments: [DefaultArgument(label: "more", literal: "[]", typed: "[] as [Int]")]
    )
    private let reset = MutationMethod(name: "reset", isMutating: true, parameterCount: 0)

    /// A default can do nothing (`append(more: [])`), so the verdict says what it rests on.
    @Test(arguments: [ValueSemanticVerifyResult.Status.verifiedSafe, .confirmedLeak(repro: "copy, then append")])
    func aVerdictNamesTheCallsMadeWithDefaults(status: ValueSemanticVerifyResult.Status) {
        let (found, measured) = result([append, reset]) { $0.contains("append") ? status : .verifiedSafe }
        #expect(found.status == status)
        #expect(measured == 2)
        let report = ValueSemanticVerifyReport.render(results: [found], moduleName: "M")
        #expect(report.contains("Log — with default arguments only: `append(more: [])`\n"), "\(report)")
        // Nothing to say without such a call.
        #expect(result([reset]) { _ in status }.result.note == nil)
    }

    /// More calls to draw from make the sequence that shows a leak rarer, so what the type did without
    /// the defaulted ones is settled first.
    @Test(arguments: [
        ValueSemanticVerifyResult.Status.confirmedLeak(repro: "copy, then reset"),
        .error(reason: "trapped"), .buildFailed(detail: "private"),
    ])
    func aDefaultedCallNeverReplacesWhatTheTypeDidWithoutIt(status: ValueSemanticVerifyResult.Status) {
        let (found, measured) = result([append, reset]) { $0.contains("append") ? .verifiedSafe : status }
        #expect(found.status == status)
        #expect(found.note == nil)
        #expect(measured == 1)
    }

    /// `private`, `@_spi` or an actor can stop such a call from compiling, and an empty value can make it
    /// trap. The type keeps the verdict it has without the call.
    @Test(arguments: [ValueSemanticVerifyResult.Status.buildFailed(detail: "private"), .error(reason: "trapped")])
    func aFailingCallDoesNotCostTheVerdict(failure: ValueSemanticVerifyResult.Status) {
        let found = result([append, reset]) { $0.contains("append") ? failure : .verifiedSafe }.result
        #expect(found.status == .verifiedSafe)
        #expect(found.note == "left out, because the check failed with them: `append(more: [])`")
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
        // An overload without the labels isn't this one. The stub may not import what declares `Logger`.
        let labelled = try candidate(
            "func reduce(state: AppState, action: AppAction, by: Double = 1, to: Logger? = nil) -> AppState { state }"
        )
        #expect(ActionSequenceStubEmitter.makeReducerCall(labelled)
            == "({ reduce(state: $0, action: $1, by: 1 as Double, to: nil) })")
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
        for pin in [nil, "App.reduce"] {
            let chosen = try VerifyInteractionPipeline.resolveCandidate(candidates: candidates, pinRaw: pin)
            #expect(chosen.qualifiedName == "App.reduce")
        }
        // The survey pins by exact name: the free function's evidence must not come from `App.reduce`.
        for pin in ["reduce", "Sub.step"] {
            let chosen = try VerifyInteractionPipeline.resolveCandidate(candidates: candidates, pinRaw: pin)
            #expect(chosen.qualifiedName == pin)
            #expect(try ReducerPin.select(pin, from: candidates) == [chosen])
        }
    }

    @Test
    func aDefaultedReducerNeverMakesAPinAmbiguous() throws {
        let candidates = ReducerDiscoverer.discover(source: """
        enum One { static func reduce(_ s: OneState, _ a: OneAction) -> OneState { s } }
        enum Two { static func reduce(_ s: TwoState, _ a: TwoAction, log: Bool = false) -> TwoState { s } }
        """, file: "F.swift")
        #expect(try ReducerPin.select("reduce", from: candidates).map(\.qualifiedName) == ["One.reduce"])
        #expect(try ReducerPin.select("Two.reduce", from: candidates).map(\.qualifiedName) == ["Two.reduce"])
        #expect(try ReducerPin.select("Three.reduce", from: candidates).isEmpty)
        // With no usable pin, every reducer one could name is listed.
        let more = candidates + ReducerDiscoverer.discover(
            source: "enum Three { static func reduce(_ s: ThreeState, _ a: ThreeAction) -> ThreeState { s } }",
            file: "G.swift"
        )
        #expect(throws: VerifyInteractionError.requiresPin(candidates: ["One.reduce", "Two.reduce", "Three.reduce"])) {
            try VerifyInteractionPipeline.resolveCandidate(candidates: more, pinRaw: nil)
        }
    }
}
