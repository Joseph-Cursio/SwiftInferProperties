import Foundation
import SwiftInferCore
import Testing

/// A method that changes state only through a private helper is an action; the helper never is.
///
/// Discovery skipped private methods outright, so `selectGhost() { choose(999) }` was neither run
/// nor named as left out, and an invariant it breaks read as Verified.
@Suite("ViewModelDiscoverer — changes made through private helpers")
struct ViewModelPrivateHelperTests {

    /// The actions of one `@Observable` model with these members, plus whatever follows it in the file.
    private static func actions(_ members: String, after: String = "") throws -> [ViewModelAction] {
        let source = """
        @Observable final class Model {
            var selected: Int?
            var items: [Int] = []
            \(members)
        }
        \(after)
        """
        return try #require(ViewModelDiscoverer.discover(source: source, file: "Model.swift").first).actions
    }

    private static func names(_ members: String, after: String = "") throws -> [String] {
        try actions(members, after: after).map(\.name)
    }

    @Test("the caller of a private helper is a transitive action, and the helper is not one",
          arguments: ["private", "fileprivate"])
    func callerIsTheAction(access: String) throws {
        let actions = try Self.actions("""
        func pick() { choose(9) }
            \(access) func choose(_ id: Int) { selected = id }
        """)
        #expect(actions.map(\.name) == ["pick"])
        #expect(actions.map(\.mutatesStateDirectly) == [false])
    }

    @Test("a chain of private helpers is followed to its end, in any declaration order")
    func helperChain() throws {
        #expect(try Self.names("""
        private func first() { second() }
            func pick() { self.first() }
            private func third() { items.append(1) }
            private func second() { third() }
        """) == ["pick"])
    }

    @Test("private helpers that call each other end the search, and add nothing when neither changes state")
    func helperCycle() throws {
        #expect(try Self.names("""
        func look() { ping() }
            private func ping() { pong() }
            private func pong() { ping() }
        """).isEmpty)
    }

    @Test("a helper that only reads leaves its caller a query")
    func readingHelper() throws {
        #expect(try Self.names("""
        func total() -> Int { sum() }
            private func sum() -> Int { items.reduce(0, +) }
        """).isEmpty)
    }

    @Test("a member of a private extension is a helper, unless its own modifier is wider",
          arguments: ["private", "fileprivate"])
    func privateExtension(access: String) throws {
        #expect(try Self.names("func pick() { choose(9) }", after: """
        \(access) extension Model {
            func choose(_ id: Int) { selected = id }
            internal func clear() { selected = nil }
        }
        """) == ["clear", "pick"])
    }

    @Test("a private helper declared in a plain extension is followed too")
    func helperInExtension() throws {
        #expect(try Self.names("func pick() { choose(9) }", after: """
        extension Model {
            private func choose(_ id: Int) { selected = id }
        }
        """) == ["pick"])
    }

    @Test("a query sharing its name with a private mutator is not an action")
    func overloadedName() throws {
        #expect(try Self.names("""
        func choice() -> Int? { selected }
            func pick() { choice(9) }
            private func choice(_ id: Int) { selected = id }
        """) == ["pick"])
    }

    @Test("a static or class method is neither an action nor a helper", arguments: ["static", "class"])
    func typeMethods(keyword: String) throws {
        #expect(try Self.names("""
        func look() { Self.reset() }
            private \(keyword) func reset() { selected = nil }
        """).isEmpty)
    }

    /// A private method can't be called from another file, so a same-named one there is a different method.
    @Test("a private helper counts only in its own file")
    func helperStaysInItsFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vm-helper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = [
            "Model.swift": "@Observable final class Model { var selected: Int? }",
            "Model+Pick.swift": """
            extension Model {
                func pick() { apply() }
                private func apply() { selected = 1 }
            }
            """,
            "Model+Look.swift": """
            extension Model {
                func look() { apply() }
                private func apply() { print(selected ?? 0) }
            }
            """,
        ]
        for (name, text) in files {
            try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let model = try #require(try ViewModelDiscoverer.discover(directory: directory).first)
        #expect(model.actions.map(\.name) == ["pick"])
    }

    /// `ConventionRoleDiscoverer` resolves its actions the same way.
    @Test("a presenter's action is found through its private helper")
    func conventionRole() throws {
        let role = try #require(ConventionRoleDiscoverer.discover(source: """
        final class LoginPresenter {
            weak var view: LoginView?
            var title: String = ""
            func present() { render("x") }
            private func render(_ text: String) { title = text }
        }
        """, file: "LoginPresenter.swift").first)
        #expect(role.actions.map(\.name) == ["present"])
        #expect(role.actions.map(\.mutatesStateDirectly) == [false])
    }

    /// A verifier calls the method and checks the state at once, while the task is still running.
    @Test("a method that changes state in a task it doesn't wait for says so", arguments: [
        "func act() { Task { await load() } }",
        "func act() { Task(priority: .low) { self.selected = 1 } }",
        "func act() { Task<Void, Never>.detached { await self.load() } }",
        "func act() { queue.async { self.pick() } }",
        "func act() { begin() }\n    private func begin() { Task { await load() } }",
        "func act() { selected = 0; Task { [weak self] in await self?.load() } }",
        "func act() { selected = 0; Task { [weak self] in self?.selected = 1 } }",
        "func act() { selected = 0; Task { [weak self] in self!.items.removeAll() } }",
        "func act() { selected = 0; Task { [weak self] in self?.items[0] = 1 } }",
        "func act() { selected = 0; Task { await fill(&self.items) } }",
        // Found through the task alone, so it has to be named.
        "func act() { Task { [weak self] in await self?.load() } }",
        "func act() { Task { choice = 1 } }\n    var choice: Int { get { 0 } set { selected = newValue } }",
        "func act() { choice = 1 }\n    var choice: Int { get { 0 } set { Task { selected = newValue } } }",
        "func act() { picks = [] }\n    var picks: [Int] = [] { didSet { Task { await load() } } }",
    ])
    func startsTask(member: String) throws {
        let actions = try Self.actions("""
        \(member)
            private func load() async { selected = nil }
            private func pick() { selected = 1 }
        """)
        #expect(actions.map(\.name) == ["act"])
        #expect(actions.map(\.obstacles) == [[.startsTask, .notPublic]])
    }

    @Test("a task that changes no state is no obstacle")
    func harmlessTask() throws {
        let actions = try Self.actions("""
        public func act() { selected = 1; Task { await log() } }
            private func log() async { print(items) }
        """)
        #expect(actions.map(\.obstacles) == [[]])
    }

    struct AccessCase: Sendable {
        let member: String
        var after = ""
        let expected: Set<ViewModelActionObstacle>
    }

    @Test("a method another module can't call says so, by its own modifier or its extension's", arguments: [
        AccessCase(member: "func act() { selected = 1 }", expected: [.notPublic]),
        AccessCase(member: "public func act() { selected = 1 }", expected: []),
        AccessCase(member: "open func act() { selected = 1 }", expected: []),
        AccessCase(member: "package func act() { selected = 1 }", expected: [.notPublic]),
        AccessCase(member: "", after: "public extension Model { func act() { selected = 1 } }", expected: []),
        AccessCase(
            member: "", after: "public extension Model { internal func act() { selected = 1 } }", expected: [.notPublic]
        ),
        AccessCase(member: "@MainActor public func act() { selected = 1 }", expected: [.mainActor]),
        AccessCase(member: "@MainActor public func act() async { selected = 1 }", expected: []),
        AccessCase(member: "@AudioActor public func act() { selected = 1 }", expected: [.globalActor]),
        AccessCase(
            member: "", after: "@MainActor extension Model { public func act() { selected = 1 } }",
            expected: [.mainActor]
        ),
        AccessCase(
            member: "", after: "@MainActor extension Model { nonisolated public func act() { selected = 1 } }",
            expected: []
        ),
        AccessCase(
            member: "", after: "@MainActor extension Model { @AudioActor public func act() { selected = 1 } }",
            expected: [.globalActor]
        ),
        AccessCase(
            member: "@available(*, unavailable) public func act() { selected = 1 }", expected: [.unavailable]
        ),
        AccessCase(member: "@available(*, deprecated) public func act() { selected = 1 }", expected: []),
        AccessCase(member: "#if os(iOS)\npublic func act() { selected = 1 }\n#endif", expected: [.notCompiled]),
        AccessCase(member: "#if os(macOS)\npublic func act() { selected = 1 }\n#endif", expected: []),
        // The same method on two platforms is one action, and nothing is left out.
        AccessCase(
            member: "#if os(iOS)\npublic func act() { selected = 1 }\n#else\n"
                + "public func act() { selected = 2 }\n#endif",
            expected: []
        ),
    ])
    func access(_ example: AccessCase) throws {
        let actions = try Self.actions(example.member, after: example.after)
        #expect(actions.map(\.obstacles) == [example.expected])
    }
}
