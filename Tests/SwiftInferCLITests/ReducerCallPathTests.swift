import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// The generated program must run the reducer the report names, not another function of its name.
struct ReducerCallPathTests {

    private static func candidates(_ source: String) -> [ReducerCandidate] {
        ReducerDiscoverer.discover(source: source, file: "F.swift")
    }

    private static func stub(_ candidate: ReducerCandidate, module: String = "Core") throws -> String {
        try ActionSequenceStubEmitter.emit(.init(candidate: candidate, userModuleName: module))
    }

    /// `App.reduce` alone would be the module's free `reduce`, or a top-level `App`'s.
    @Test
    func aNestedReducerIsCalledByItsFullPath() throws {
        let candidate = try #require(Self.candidates("""
        public enum Shop {
            public enum Cart {
                public struct App {
                    public struct State {}
                    public enum Action { case reset }
                    public static func reduce(_ s: State, _ a: Action) -> State { s }
                }
            }
        }
        """).first)
        // Reports, pins and the seed keep the short name.
        #expect(candidate.qualifiedName == "App.reduce")
        let stub = try Self.stub(candidate, module: "App")
        #expect(stub.contains("state = Shop.Cart.App.reduce(state, action)"))
        #expect(stub.contains("var state = Shop.Cart.App.State()"))
        #expect(stub.contains("forCaseIterable: Shop.Cart.App.Action.self"))
        let trace = InteractionTraceEmitter.emit(.init(candidate: candidate, userModuleName: "App"))
        #expect(trace.contains("struct App_reduce_InteractionTrace"))
        #expect(trace.contains("state = Shop.Cart.App.reduce(state, action)"))
        #expect(trace.contains("var state = Shop.Cart.App.State()"))
        #expect(trace.contains("forCaseIterable: Shop.Cart.App.Action.self"))
    }

    /// State and Action are looked up from the reducer's own scope, whatever declares them.
    @Test(arguments: [
        ("enum App { static func reduce(_ s: AppState, _ a: AppAction) -> AppState { s } }", "App", "AppState"),
        ("extension Shop.App { static func reduce(_ s: AppState, _ a: AppAction) -> AppState { s } }",
         "Shop.App", "AppState"),
        ("enum Shop { enum App { static func reduce(_ s: AppState, _ a: AppAction) -> AppState { s } } }",
         "Shop.App", "AppState"),
        ("enum Shop { enum App { struct State {}; static func reduce(_ s: App.State, _ a: A) -> App.State { s } } }",
         "Shop.App", "Shop.App.State"),
        ("enum Shop { enum App { static func reduce(_ s: Shop.App.State, _ a: A) -> Shop.App.State { s } } }",
         "Shop.App", "Shop.App.State"),
        ("struct State {}; enum Shop { struct State {}; "
            + "enum App { static func reduce(_ s: State, _ a: A) -> State { s } } }", "Shop.App", "Shop.State"),
        ("struct State {}; enum Shop { enum App { static func reduce(_ s: State, _ a: A) -> State { s } } }",
         "Shop.App", "State"),
        ("enum Shop { struct Item {}; enum App { static func reduce(_ s: [Item], _ a: A) -> [Item] { s } } }",
         "Shop.App", "[Shop.Item]"),
    ])
    func namesAreResolvedInTheReducersScope(source: String, type: String, state: String) throws {
        let spelled = try #require(Self.candidates(source).first).spelled
        #expect(spelled.type == type)
        #expect(spelled.state == state)
    }

    /// A feature nested in another is compiled in with any top-level feature of its name.
    @Test
    func aNestedFeatureIsBuiltByItsFullPath() throws {
        func feature(_ name: String) -> String {
            """
            struct \(name): Reducer {
                struct State { let id: UUID }
                enum Action { case tap }
                var body: some Reducer { Reduce { state, action in .none } }
            }
            """
        }
        func list(_ child: String, name: String = "List") -> String {
            "struct \(name): Reducer { struct State {}; enum Action { case rows(IdentifiedActionOf<\(child)>) }\n"
                + "var body: some Reducer { Reduce { state, action in .none } } }"
        }
        let archive = "struct Archive { \(feature("Row")) \(list("Row")) }\n"
        let candidates = Self.candidates("import ComposableArchitecture\n" + archive + feature("Row")
            + list("Row", name: "Top") + list("Archive.Row", name: "Other"))
        // The two `Row`s had one name, and so one identity.
        #expect(candidates.map(\.qualifiedName) == [
            "Archive.Row.body", "List.body", "Row.body", "Top.body", "Other.body",
        ])
        let nested = try Self.stub(#require(candidates.first))
        #expect(nested.contains("let reducer = Archive.Row()"))
        #expect(nested.contains("Gen.always(Archive.Row.Action.tap)"))
        // A list holds the `Row` that Swift finds from where the list is.
        let children = ["List": "Archive.Row", "Top": "Row", "Other": "Archive.Row"]
        for (name, child) in children {
            let parent = try #require(candidates.first { $0.enclosingTypeName == name })
            let resolved = IdentifiedActionResolver.resolve(parent, among: candidates)
            #expect(resolved.actionCases.first?.resolvedElement?.childActionValue == "\(child).Action.tap")
        }
    }

    /// If the program can't see the type `App`, `App.reduce` is the module's own function.
    @Test(arguments: [
        ("enum App { static func", "App"), ("enum `App` { static func", "`App`"),
        ("struct App<Model> { static func", "App"),
        ("enum App {}; extension App.Router { static func", "App"),
        // `App` can only be the module.
        ("extension App.Router { static func", nil),
        // A module can't be extended, so this `App` is a type of another module.
        ("extension App { static func", "App"),
        ("enum Shop { enum App { static func", nil), ("enum Apple { static func", nil), ("func", nil),
    ])
    func aTypeNamedLikeItsModuleIsCheckedToBeOne(declaration: String, root: String?) throws {
        let isOpen = declaration.filter { $0 == "{" }.count - declaration.filter { $0 == "}" }.count
        let source = "\(declaration) reduce(_ s: AppState, _ a: AppAction) -> AppState { s }"
            + String(repeating: " }", count: isOpen)
        let candidate = try #require(Self.candidates(source).first)
        let stub = try Self.stub(candidate, module: "App")
        #expect(stub.contains("typealias NotTheModule = \(root ?? "")\n") == (root != nil))
        #expect(try !Self.stub(candidate).contains("NotTheModule"))
    }

    /// Without its labels, the call could only be another function's.
    @Test
    func labelsAreWritten() throws {
        func call(_ source: String) throws -> String {
            ActionSequenceStubEmitter.makeReducerCall(try #require(Self.candidates(source).first))
        }
        #expect(try call("func reduce(state: AppState, action: AppAction) -> AppState { state }")
            == "({ reduce(state: $0, action: $1) })")
        #expect(try call("enum App { static func reduce(into s: inout AppState, _ a: AppAction) {} }")
            == "({ App.reduce(into: &$0, $1) })")
        #expect(try call("func reduce(action: AppAction, state: AppState?) -> AppState { state! }")
            == "({ reduce(action: $0, state: $1 as AppState?) })")
        #expect(try call("func reduce(_ s: AppState, _ a: AppAction) -> AppState { s }") == "reduce")
        // An operator is called without them.
        #expect(try call("func + (lhs: AppState, rhs: AppAction) -> AppState { lhs }") == "+")
    }
}
