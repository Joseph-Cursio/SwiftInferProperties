import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// How a reducer with defaulted parameters is called, and chosen by `--reducer` (#762).
struct DefaultedReducerCallTests {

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
        // An overload without the labels isn't this one. A type the stub can't name fails the build.
        let labelled = try candidate(
            "func reduce(state: AppState, action: AppAction, by: Double = 1, to: Logger? = nil) -> AppState { state }"
        )
        #expect(ActionSequenceStubEmitter.makeReducerCall(labelled)
            == "({ reduce(state: $0, action: $1, by: 1 as Double, to: nil as Logger?) })")
        let plain = try candidate("func reduce(_ s: AppState, _ a: AppAction) -> AppState { s }")
        #expect(ActionSequenceStubEmitter.makeReducerCall(plain) == "reduce")

        let stub = try ActionSequenceStubEmitter.emit(
            .init(candidate: pure, userModuleName: "M")
        )
        #expect(stub.contains("// Signature: state-action-returns-state, called with `log: false`"))
        #expect(stub.contains("state = ({ App.reduce($0, $1, log: false) })(state, action)"))
    }

    /// `.refresh` can be idempotent for `step: 0` alone, so a pass is partial, and the evidence says why.
    @Test
    func aVerdictAtTheDefaultsIsPartial() throws {
        let source = "enum App { static func reduce(_ s: AppState, _ a: AppAction, step: Int = 0) -> AppState { s } }"
        let candidate = try #require(ReducerDiscoverer.discover(source: source, file: "F.swift").first)
        let alphabet = ["refresh", "reset"].map { ActionCaseSpec(name: $0, parameters: []) }
        let coverage = ActionCoverage(of: candidate, family: .idempotence, alphabet: alphabet)
        #expect(coverage.disclosure == "partial exploration: only called with `step: 0`")
        #expect(coverage.notFullyTried == 2)
        let result = VerifyInteractionPipeline.foldPartialExplorationDisclosure(
            .init(outcome: .measuredBothPass, detail: "clean=32"), coverage: coverage
        )
        #expect(result.detail == "clean=32 | partial exploration: only called with `step: 0`")
        #expect(result.excludedActionCount == 2)
        #expect(!coverage.leftOutActions)
        // An action the run never sent is named too.
        let unknown = ActionCoverage(of: candidate, family: .idempotence, alphabet: [])
        #expect(unknown.disclosure == "partial exploration: explored 1 of 1 action types "
            + "(partly tried: AppAction (its cases weren't found)), only called with `step: 0`")
        #expect(ActionCoverage(of: candidate, family: .unknownActionIsNoOp, alphabet: alphabet).notFullyTried == 1)
    }

    /// The generated program imports the module without `@testable`, and writes `App.reduce(…)`.
    @Test(arguments: [
        ("public enum App { public static func", true), ("open class App { open class func", true),
        ("public extension App { static func", true), ("extension App { public static func", true),
        ("public func", true), ("extension App.Router { public static func", true),
        ("public enum `App` { public static func", true),
        ("public enum App { static func", false), ("enum App { public static func", false),
        ("extension App { static func", false), ("public extension App { internal static func", false),
        ("public struct App { public func", false), ("func", false),
    ])
    func onlyAReachableReducerIsCalledWithDefaults(declaration: String, isReachable: Bool) throws {
        func candidate(_ rest: String) throws -> ReducerCandidate {
            let source = "\(declaration) reduce(_ s: AppState, _ a: AppAction\(rest)) -> AppState { s }"
                + (declaration.contains("{") ? " }" : "")
            return try #require(ReducerDiscoverer.discover(source: source, file: "F.swift").first)
        }
        func isDeclined(_ candidate: ReducerCandidate, in module: String) -> Bool {
            VerifyInteractionPipeline.unreachableDefaultedReducer(candidate, moduleName: module) != nil
        }
        let defaulted = try candidate(", log: Bool = false")
        #expect(isDeclined(defaulted, in: "Core") == !isReachable)
        // There, `App.reduce` can be the module's own function.
        #expect(isDeclined(defaulted, in: "App") == (!isReachable || defaulted.enclosingTypeName != nil))
        #expect(try !isDeclined(candidate(""), in: "App"))
    }

    @Test
    func aReSwiftStateKeepsItsOptionalType() throws {
        let candidate = try #require(ReducerDiscoverer.discover(
            source: "func reduce(action: AppAction, state: AppState?, log: Bool = false) -> AppState { state! }",
            file: "F.swift"
        ).first)
        #expect(ActionSequenceStubEmitter.makeReducerCall(candidate)
            == "({ reduce(action: $0, state: $1 as AppState?, log: false) })")
    }

    @Test
    func theRegressionTestImportsWhatADefaultNeeds() throws {
        func trace(_ rest: String) throws -> String {
            let source = "func reduce(_ s: AppState, _ a: AppAction\(rest)) -> AppState { s }"
            let candidate = try #require(ReducerDiscoverer.discover(source: source, file: "F.swift").first)
            return InteractionTraceEmitter.emit(.init(candidate: candidate, userModuleName: "Core"))
        }
        #expect(try trace(", now: TimeInterval = 0").contains("import Foundation\n"))
        #expect(try !trace("").contains("import Foundation"))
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

    /// Reducers of one State and Action are verified as one, unless a pin names one of them.
    @Test
    func verifyAndDiscoverPickTheSameReducer() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pin-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try """
        enum App { static func reduce(_ s: AppState, _ a: AppAction) -> AppState { s } }
        func reduce(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s }
        enum Sub { static func reduceAll(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s } }
        """.write(to: sources.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
        let discovered = try ReducerDiscoverer.discover(directory: sources)
        for (pin, name) in [("reduce", "reduce"), ("App.reduce", "App.reduce"), ("reduceAll", "Sub.reduceAll")] {
            #expect(try ReducerPin.select(pin, from: discovered).map(\.qualifiedName) == [name])
            let verified = try VerifyInteractionPipeline.resolveAndEmit(
                target: "App", workingDirectory: root, pinRaw: pin
            )
            #expect(verified.candidate.qualifiedName == name)
        }
        let unpinned = try VerifyInteractionPipeline.resolveAndEmit(target: "App", workingDirectory: root)
        #expect(unpinned.candidate.qualifiedName == "App.reduce")
    }

    /// An overloaded name means the reducer that isn't merged with another, as it does in the survey.
    @Test
    func aPinForOverloadsKeepsItsMeaning() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pin-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try """
        enum App { static func reduce(_ s: AppState, _ a: AppAction) -> AppState { s } }
        enum Root {
            static func reduce(_ s: AppState, _ a: AppAction) -> AppState { s }
            static func reduce(_ s: SubState, _ a: SubAction) -> SubState { s }
        }
        """.write(to: sources.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
        let verified = try VerifyInteractionPipeline.resolveAndEmit(
            target: "App", workingDirectory: root, pinRaw: "Root.reduce"
        )
        #expect(verified.candidate.stateTypeName == "SubState")
    }
}
