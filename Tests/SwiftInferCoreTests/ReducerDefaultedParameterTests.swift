import Foundation
@testable import SwiftInferCore
import Testing

/// Reducers that declare more than a State and an Action, where a caller may leave the rest out (#762).
struct ReducerDefaultedParameterTests {

    private func discover(_ source: String) -> [ReducerCandidate] {
        ReducerDiscoverer.discover(source: source, file: "F.swift")
    }

    @Test(arguments: [
        ("func reduce(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s }", ["log: false"]),
        ("func reduce(_ s: inout AppState, _ a: AppAction, depth: Int = -1) {}", ["depth: -1"]),
        (
            "func handle(_ s: inout AppState, _ a: AppAction, a: String? = nil, b: [Int] = []) -> Effect<AppAction> {}",
            ["a: nil", "b: []"]
        ),
        // The literal alone would be an `Int`.
        ("func reduce(_ s: AppState, _ a: Move, by: Double = 1) -> AppState { s }", ["by: 1"]),
    ])
    func findsAReducerWhoseExtraParametersHaveDefaults(source: String, arguments: [String]) throws {
        let candidates = discover(source)
        let candidate = try #require(candidates.first)
        #expect(candidates.count == 1)
        #expect(candidate.stateTypeName == "AppState")
        #expect(candidate.defaultedArguments.map(\.text) == arguments)
    }

    @Test
    func readsReSwiftOrderPastADefault() throws {
        let candidate = try #require(discover(
            "func appReducer(action: AppAction, state: AppState?, log: Bool = false) -> AppState { state! }"
        ).first)
        #expect(candidate.carrierKind == .reSwift)
        #expect(candidate.defaultedArguments.map(\.text) == ["log: false"])
        #expect(candidate.leadingLabels == ["action", "state"])
    }

    @Test(arguments: [
        // A third value is needed.
        "func reduce(_ state: AppState, _ action: AppAction, _ env: Env) -> AppState { state }",
        "func reduce(_ state: AppState, _ action: AppAction, env: Env, log: Bool = false) -> AppState { state }",
        // Read in the declaration's scope, or different each time.
        "func reduce(_ state: AppState, _ action: AppAction, env: Env = .live) -> AppState { state }",
        "func reduce(_ state: AppState, _ action: AppAction, now: Date = Date()) -> AppState { state }",
        #"func reduce(_ state: AppState, _ action: AppAction, tag: String = "\(prefix)") -> AppState { state }"#,
        // No label says which function is meant.
        "func reduce(_ state: AppState, _ action: AppAction, _ depth: Int = 0) -> AppState { state }",
        // Nothing fixes the generic type.
        "func reduce(_ state: AppState, _ action: AppAction, clock: (some Clock)? = nil) -> AppState { state }",
        // One argument is enough, so it isn't a State and an Action.
        "func reduce(_ state: AppState, a: Int = 0, b: Int = 1) -> AppState { state }",
        // The caller may see another function instead.
        "@available(macOS 99, *) func reduce(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s }",
        "@_spi(P) func reduce(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s }",
        "var run: Int { func reduce(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s }; return 1 }",
        // The shape of a reducer, and not one.
        "func signURL(_ url: URL, _ expires: TimeAmount, method: String = \"GET\") -> URL { url }",
    ])
    func skipsWhatIsNotACallToAReducer(source: String) {
        #expect(discover(source).isEmpty)
    }

    @Test
    func twoParametersMatchWhateverTheirDefaultsOrNames() throws {
        let candidate = try #require(discover(
            "func step(_ state: Board = Board(), _ next: Move = .none) -> Board { state }"
        ).first)
        #expect(candidate.defaultedArguments.isEmpty)
        #expect(candidate.signatureDescription == candidate.signatureShape.rawValue)
    }

    /// Two candidates of one name share their identities and make `--reducer` ambiguous.
    @Test(arguments: [
        "static func reduce(_ state: AppState, _ action: AppAction) -> AppState { state }",
        "static func reduce(_ state: SubState, _ action: SubAction) -> SubState { state }",
        "static func reduce(_ state: AppState, _ action: AppAction, depth: Int = 0) -> AppState { state }",
    ])
    func aDefaultedReducerNeedsItsNameToItself(other: String) {
        func defaulted(_ source: String) -> [ReducerCandidate] {
            discover(source).filter { !$0.defaultedArguments.isEmpty }
        }
        let reducer = "static func reduce(_ state: AppState, _ action: AppAction, log: Bool = false) -> AppState"
            + " { state }"
        #expect(defaulted("enum App { \(reducer) }").count == 1)
        #expect(defaulted("enum App { \(reducer); \(other) }").isEmpty)
        #expect(defaulted("enum Outer { enum App { \(reducer) } }\nextension Outer.App { \(other) }").isEmpty)
        #expect(defaulted("enum App { \(reducer) }; enum Sub { \(other) }").contains { $0.enclosingTypeName == "App" })
        // The other one is dropped only if it takes defaults too.
        #expect(discover("enum App { \(reducer); \(other) }").count == (other.contains("depth") ? 0 : 1))
    }

    /// Each of these could take the call `App.reduce(state, action, log: false)`.
    @Test(arguments: [
        "static let reduce = Runner()",
        "static func reduce(_ s: AppState, _ a: AppAction, log: Bool?) -> AppState { s }",
        "func reduce(_ s: AppState, _ a: AppAction, log: Bool) -> AppState { s }",
        "private static func reduce<L>(_ s: AppState, _ a: AppAction, log: L) -> AppState { s }",
        "}\nextension App { static let reduce = Runner()",
        "}\nstruct Other { static func reduce(_ s: Int, _ a: Int, log: Bool) }\nenum N { typealias App = Other",
        "}\nextension Reduces { static var reduce: Runner { Runner() }",
    ])
    func aDefaultedReducerIsTheOnlyOneOfItsName(other: String) {
        let method = "static func reduce(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s }"
        #expect(discover("enum App { \(method)\n\(other) }").isEmpty)
        // A two-parameter reducer is found as it always was.
        let plain = method.replacingOccurrences(of: ", log: Bool = false", with: "")
        #expect(!discover("enum App { \(plain)\n\(other) }").isEmpty)
    }

    @Test
    func aFreeDefaultedReducerIsTheOnlyFreeOneOfItsName() {
        let function = "func reduce(_ s: AppState, _ a: AppAction, log: Bool = false) -> AppState { s }\n"
        #expect(discover(function + "let reduce = Runner()").isEmpty)
        #expect(discover(function + "private func reduce(_ s: AppState, _ a: AppAction, log: Bool?) {}").isEmpty)
        #expect(discover(function + "enum App { static let reduce = Runner() }").count == 1)
    }

    @Test
    func theOtherOneIsSeenInAnotherFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("overload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let extensions = [
            "A.swift": "func reduce(_ state: S, _ action: A, log: Bool = false) -> S { state }",
            "B.swift": "func reduce(_ state: S, _ action: A) -> S { state }",
        ]
        for (name, method) in extensions {
            try "extension App { static \(method) }"
                .write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let candidates = try ReducerDiscoverer.discover(directory: directory)
        #expect(candidates.map { $0.location.hasSuffix("B.swift:1") } == [true])
    }

    @Test
    func namesTheDefaultsAndKeepsThemWhenStored() throws {
        let candidate = try #require(discover(
            "func reduce(_ s: AppState, _ a: AppAction, log: Bool = false, depth: Int = 0) -> AppState { s }"
        ).first)
        #expect(candidate.signatureDescription == "state-action-returns-state, called with `log: false, depth: 0`")
        let data = try JSONEncoder().encode(candidate)
        #expect(try JSONDecoder().decode(ReducerCandidate.self, from: data) == candidate)
        // A record from before the field.
        var record = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        record["defaultedArguments"] = nil
        record["leadingLabels"] = nil
        let older = try JSONSerialization.data(withJSONObject: record)
        #expect(try JSONDecoder().decode(ReducerCandidate.self, from: older).defaultedArguments.isEmpty)
    }
}
