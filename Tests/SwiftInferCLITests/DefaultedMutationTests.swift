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
        let candidates = ValueSemanticDiscoverer.discover(
            typeDecls: corpus.typeDecls, functions: corpus.summaries, names: DeclaredNames(sources: [source])
        )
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

    /// The verifier writes the bare name of a type, so nothing inside a nested one is called with defaults.
    @Test
    func aTypeIsSpelledFromTheTopLevel() throws {
        let corpus = FunctionScanner.scanCorpus(source: """
        enum Outer { struct Buffer { func trim(by: Int = 1) {} } }
        extension Outer.Buffer { typealias Size = Int; func grow(by: Size = 1, other: Self? = nil) {} }
        """, file: "F.swift")
        let values = corpus.summaries.flatMap(\.parameters).map(\.defaultArgument?.typed)
        #expect(values == [nil, "1 as Outer.Buffer.Size", "nil as Outer.Buffer?"])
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
        "mutating func load<T>(item: T? = nil) {}",
        "mutating func load(item: (some Tag)? = nil) {}",
        "mutating func load(item: @autoclosure () -> Bool = false) {}",
        // Where the caller can't see the function, Swift may run what it can see.
        "private mutating func load(by: Int = 1) {}", "fileprivate mutating func load(by: Int = 1) {}",
        "@available(macOS 99, *) mutating func load(by: Int = 1) {}", "@_spi(P) mutating func load(by: Int = 1) {}",
        "@_disfavoredOverload mutating func load(by: Int = 1) {}",
        "#if FLAG\nmutating func load(by: Int = 1) {}\n#endif",
        "}\nprivate extension Buffer { mutating func load(by: Int = 1) {}",
        "}\n@available(*, unavailable) extension Buffer { mutating func load(by: Int = 1) {}",
        "var other: Int { mutating func load(by: Int = 1) {}; return 1 }",
    ])
    func leavesOutTheRest(method: String) throws {
        #expect(try calls("mutating func reset() {}\n\(method)") == ["reset()"])
    }

    /// Each of these could take the call `load(by: 1)`, or hide that `load(by:)` can't be called.
    @Test(arguments: [
        "var load: Loader", "var load = Loader()", "lazy var load = Loader()", "var (load, other) = (Loader(), 1)",
        "var load: Loader { get { Loader() } set {} }", "var `load` = Loader()", "static let load = Loader()",
        "#if DEBUG\nvar load = Loader()\n#endif",
        "mutating func load(by: Int?) {}", "mutating func load<T>(by: T) {}", "static func load(by: Int) {}",
        "private func load(by: Any) {}", "func load(_ by: Int) {}",
        "}\nextension Buffer { var load: Loader { get { Loader() } set {} }",
        "}\nprotocol Loads {}\nextension Loads { var load: Loader { Loader() }",
        "}\ntypealias Alias = Buffer\nextension Alias { func load(by: Int?) {}",
        "}\nenum Outer { struct Buffer {}\n}\nextension Outer.Buffer { func load(by: Int?) {}",
        // Another type has the last part of the extended protocol's or alias's name.
        "}\nprotocol Loads {}\nenum Outer { struct Loads {} }\nextension Loads { func load(by: Int?) {}",
        "}\nenum Outer { typealias State = Buffer }\nstruct State {}\nextension Outer.State { func load(by: Int?) {}",
        "}\nstruct Pool<T> { typealias Entry = Buffer }\nextension Pool<Int>.Entry { func load(by: Int?) {}",
        // `Buffer`, as the caller writes it, may be `Other`.
        "}\nstruct Other { mutating func load(by: Int) {} }\nenum Outer { typealias Buffer = Other",
        "}\nlet Buffer = Other()\nstruct Other { mutating func load(by: Int) {}",
        // Backticks don't make another type.
        "}\nextension `Buffer` { func load(by: Int?) {}",
        // Compiled or not, on this machine or another.
        "}\n#if os(OSX)\nextension Buffer { func load(by: Int?) {} }\n#endif\nenum End {",
        "}\n#if os(Linux)\nextension Buffer { func load(by: Int?) {} }\n#endif\nenum End {",
    ])
    func leavesOutAMethodThatIsNotAloneInItsName(other: String) throws {
        #expect(try calls("mutating func reset() {}\nmutating func load(by: Int = 1) {}\n" + other) == ["reset()"])
    }

    @Test(arguments: [
        "struct Inner { var load = Loader() }", "var other: Int { let load = 1; return load }",
        "}\nstruct Other { func load(by: Int?) {}", "}\nclass Base { func load(by: Int?) {}",
        "}\nfunc load(by: Int?) { let load = 1",
        // The method meets the requirement.
        "}\nprotocol Loads { mutating func load(by: Int)",
    ])
    func aNameThatCannotTakeTheCallDoesNotCount(other: String) throws {
        #expect(try calls("mutating func load(by: Int = 1) { let load = by }\n" + other) == ["load(by: 1)"])
    }

    /// A subclass's method may be an override or an overload, and a superclass may be named by an alias.
    @Test(arguments: [
        ("", true), (": Hashable, @unchecked Sendable", true), (": Base", false), (": Alias & P", false),
        // A scanned protocol has the same last name.
        (": Net.Client", false),
        // The sources give the standard name to a class.
        (": ObservableObject", false),
    ])
    func aSuperclassesNamesCount(inheriting: String, isCalled: Bool) throws {
        let source = """
        class Base { func rename(to: String?) {} }
        protocol Client {}
        enum Net { typealias Client = Base }
        typealias ObservableObject = Base
        final class Node\(inheriting) { func rename(to: String = "b") {} }
        """
        let functions = FunctionScanner.scanCorpus(source: source, file: "Node.swift").summaries
        let surface = StableIdentityDiscoverer.mutationSurface(
            of: "Node", functions: functions, names: DeclaredNames(sources: [source])
        )
        #expect(surface.map { $0.arguments != nil } == [isCalled])
    }

    /// Without the sources, nothing shows that a method is alone in its name.
    @Test
    func noDefaultIsPassedWithoutTheSources() {
        let functions = FunctionScanner.scanCorpus(
            source: "final class Node { func rename(to: String = \"b\") {} }", file: "Node.swift"
        ).summaries
        let surface = StableIdentityDiscoverer.mutationSurface(of: "Node", functions: functions)
        #expect(surface.map { $0.arguments == nil } == [true])
    }

    /// `import` alone doesn't show the verifier an `internal` method.
    @Test
    func noDefaultIsPassedWithoutTestableImport() {
        let job = ValueSemanticVerifier.job(
            "Log", at: location, surface: [append, reset], gateReason: nil, passesDefaults: false
        ) { $0 ? "defaults" : "none" }
        #expect(job.stub == "none")
        #expect(job.defaultedCalls.isEmpty)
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

    /// An actor can stop such a call from compiling, and an empty value can make it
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
}
