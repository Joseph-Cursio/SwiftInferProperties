import SwiftInferCore
import Testing

/// The ways a method can write state without a plain `field = value`.
///
/// A method discovery doesn't recognise as an action is neither run by `verify-interaction` nor
/// named as left out, so an invariant it breaks can read as Verified.
@Suite("ViewModelDiscoverer — the ways a method writes state")
struct ViewModelStateWriteTests {

    private static func actions(_ members: String) throws -> [ViewModelAction] {
        let source = """
        @Observable final class Model {
            var items: [Int] = []
            var groups: [String: [Int]] = [:]
            var draft: Draft?
            var count = 0
            @ObservationIgnored var log: [Int] = []
            \(members)
        }
        """
        return try #require(ViewModelDiscoverer.discover(source: source, file: "Model.swift").first).actions
    }

    @Test("a write through a subscript, an optional chain or inout is a direct mutation", arguments: [
        "items[0] = 1",
        "self.items[0] += 1",
        "groups[key]?[0] = 1",
        "groups[key, default: []].append(1)",
        "groups[key]?.removeAll()",
        "draft?.title = key",
        "draft!.title = key",
        "swap(&items[0], &items[1])",
        "load(into: &self.items)",
        "run { [weak self] in self?.count = 1 }",
        "run { [weak self] in self?.items.removeAll() }",
    ])
    func directWrites(statement: String) throws {
        let actions = try Self.actions("func act(_ key: String) { \(statement) }")
        #expect(actions.map(\.name) == ["act"])
        #expect(actions.map(\.mutatesStateDirectly) == [true])
    }

    @Test("reading through the same syntax is not", arguments: [
        "print(items[0])",
        "let first = groups[key]?.first",
        "var copy = items; copy[0] = 1",
        "if items[0] == 1 { print(key) }",
        "log[0] = 1",
        "run { [weak self] in self?.look() }",
    ])
    func reads(statement: String) throws {
        #expect(try Self.actions("""
        func act(_ key: String) { \(statement) }
            func look() -> Int { count }
        """).isEmpty)
    }

    @Test("a call on an optional self reaches a private helper")
    func optionalSelfCall() throws {
        let actions = try Self.actions("""
        func act() { run { [weak self] in self?.bump() } }
            private func bump() { count += 1 }
        """)
        #expect(actions.map(\.name) == ["act"])
        #expect(actions.map(\.mutatesStateDirectly) == [false])
    }

    /// Calling `handler()` changes nothing; calling what it returns does, and that isn't an action here.
    @Test("a method that only returns a closure hasn't run it", arguments: ["", "return "])
    func returnedClosure(keyword: String) throws {
        let only = "func handler() -> () -> Void { \(keyword){ [weak self] in self?.count = 1 } }"
        #expect(try Self.actions(only).isEmpty)
        let both = "func handler() -> () -> Void { count = 0; \(keyword){ print(1) } }"
        #expect(try Self.actions(both).map(\.name) == ["handler"])
    }

    @Test("assigning a property whose accessor writes state is an action", arguments: [
        "var twice: Int { get { count * 2 } set { count = newValue / 2 } }",
        "@ObservationIgnored var twice = 0 { didSet { count = twice } }",
        "@ObservationIgnored var twice = 0 { willSet { bump() } }",
        """
        var twice: Int { get { inner } set { inner = newValue } }
            var inner: Int { get { count } set { count = newValue } }
        """,
    ])
    func accessors(property: String) throws {
        let actions = try Self.actions("""
        \(property)
            func act() { twice = 4 }
            private func bump() { count += 1 }
        """)
        #expect(actions.map(\.name) == ["act"])
        #expect(actions.map(\.mutatesStateDirectly) == [false])
    }

    @Test("an accessor that writes no state leaves its writer a query")
    func inertAccessor() throws {
        #expect(try Self.actions("""
        @ObservationIgnored var level = 0 { didSet { print(level) } }
            func act() { level = 4 }
        """).isEmpty)
    }
}
