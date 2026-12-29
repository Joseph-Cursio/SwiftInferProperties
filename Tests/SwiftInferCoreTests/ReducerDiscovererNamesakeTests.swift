@testable import SwiftInferCore
import Testing

/// Which declarations are reducers, and what each is called when another has its name.
struct ReducerDiscovererNamesakeTests {

    private static func names(_ source: String) -> [String] {
        ReducerDiscoverer.discover(source: source, file: "F.swift").map(\.qualifiedName)
    }

    private static func till(_ name: String = "Till") -> String {
        "enum \(name) { enum Action {}; struct State {}; static func reduce(_ s: State, _ a: Action) -> State { s } }"
    }

    @Test
    func aNestedNamesakeIsCalledByItsPath() throws {
        let source = "\(Self.till())\nenum Shop { \(Self.till()) }\nenum Mall { \(Self.till("Desk")) }"
        let found = ReducerDiscoverer.discover(source: source, file: "F.swift")
        #expect(found.map(\.qualifiedName) == ["Till.reduce", "Shop.Till.reduce", "Desk.reduce"])
        #expect(found.map(\.stateTypeName) == ["Till.State", "Shop.Till.State", "Desk.State"])
        #expect(found.map(\.actionTypeName) == ["Till.Action", "Shop.Till.Action", "Desk.Action"])
        for (pin, index) in [("Till.reduce", 0), ("Shop.Till.reduce", 1), ("Desk.reduce", 2), ("Mall.Desk.reduce", 2)] {
            #expect(try ReducerPin.select(pin, from: found) == [found[index]])
        }
    }

    /// Two closures of one body, whose name is a path of four parts.
    @Test
    func aLongNameSelectsEveryClosureOfABody() throws {
        let one = ReducerCandidate(
            location: "F.swift:1", enclosingTypeName: "Mall.Shop.Till", functionName: "body",
            signatureShape: .inoutStateActionReturnsEffect, stateTypeName: "S", actionTypeName: "A"
        )
        #expect(try ReducerPin.select("Mall.Shop.Till.body", from: [one, one]).count == 2)
    }

    /// Nothing outside a body can name what it declares.
    @Test(arguments: [
        "let total: Int = { \(till()); return 0 }()", "var total: Int { \(till()); return 0 }",
        "struct App { init() { \(till()) } }", "struct App { var total: Int { get { \(till()); return 0 } } }",
    ])
    func aReducerInABodyIsNotFound(source: String) {
        #expect(Self.names(source).isEmpty)
    }

    @Test
    func codeThisPlatformDoesNotCompileIsNotScanned() {
        #expect(Self.names("#if os(Linux)\n\(Self.till())\n#else\n\(Self.till("Desk"))\n#endif") == ["Desk.reduce"])
        #expect(Self.names("#if canImport(Combine)\n\(Self.till())\n#endif") == ["Till.reduce"])
    }

    @Test
    func aListOfActionsIsNotAnAction() {
        #expect(Self.names("func reduce(_ s: AppState, _ a: AppAction...) -> AppState { s }").isEmpty)
    }
}
