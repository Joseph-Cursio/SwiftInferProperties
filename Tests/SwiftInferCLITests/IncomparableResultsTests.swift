import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// #819 - `discover` doesn't suggest a law that compares values which have no `==`.
@Suite("A law whose results can't be compared isn't suggested")
struct IncomparableResultsTests {

    private static let handlers = "struct Handlers { var all: [() -> Void] }\n"

    /// The laws that `discover --include-possible` shows for some sources, and the reason for each one that it leaves
    /// out because its results can't be compared.
    static func laws(
        in sources: String...,
        package: [String: String] = [:],
        scanning scanned: String = "Sources/Demo",
        testDirectory: String? = nil
    ) throws -> (shown: Set<String>, vetoed: [String: String]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("incomparable-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var files = package
        for (index, source) in sources.enumerated() { files["Sources/Demo/File\(index).swift"] = source }
        for (path, text) in files {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        let result = try SwiftInferCommand.Discover.collectVisibleSuggestions(
            directory: root.appendingPathComponent(scanned),
            diagnostics: DPRecordingDiagnosticOutput(), includePossible: .enabled,
            explicitTestDirectory: testDirectory.map(root.appendingPathComponent)
        )
        let reasons = result.everyCopy.compactMap { copy in
            copy.score.signals.first { $0.kind == .nonEquatableOutput }.map { (copy.templateName, $0.detail) }
        }
        return (Set(result.suggestions.map(\.templateName)), Dictionary(reasons) { first, _ in first })
    }

    @Test("every law that compares them is left out", arguments: [
        ("idempotence", "func normalize(_ value: Handlers) -> Handlers { value }"),
        ("involution", "func negate(_ value: Handlers) -> Handlers { value }"),
        ("commutativity", "func merge(_ one: Handlers, _ other: Handlers) -> Handlers { one }"),
        ("associativity", "func merge(_ one: Handlers, _ other: Handlers) -> Handlers { one }"),
        ("role-closure", "extension Handlers { func sorted() -> Handlers { self } }"),
        (
            "identity-element",
            "extension Handlers { static let empty: Handlers = Handlers(all: []) }\n"
                + "func merge(_ one: Handlers, _ other: Handlers) -> Handlers { one }"
        ),
        (
            "dual-style-consistency",
            "extension Handlers { mutating func sort() {}; func sorted() -> Handlers { self } }"
        ),
    ])
    func everyLaw(law: String, source: String) throws {
        let without = try Self.laws(in: Self.handlers + source)
        #expect(!without.shown.contains(law) && without.vetoed[law] != nil, "\(without)")
        let with = try Self.laws(in: Self.handlers + source, "extension Handlers: Equatable {}")
        #expect(with.shown.contains(law) && with.vetoed.isEmpty, "\(with)")
    }

    @Test("however the function takes and gives them back", arguments: [
        "extension Handlers { func normalized() -> Self { self } }",
        "struct Path { var parts: [String]; mutating func normalize() {} }",
        "struct Path { var parts: [String]; mutating func normalize(_ other: Path) {} }",
        "enum Outer { struct Item { var count: Int; mutating func normalize() {} } }",
        "func normalize(_ values: [Handlers]) -> [Handlers] { values }",
        "func normalize(_ value: Handlers?) -> Handlers? { value }",
        "func normalize(_ value: (Handlers, Int)) -> (Handlers, Int) { value }",
        "typealias Alias = Handlers; func normalize(_ value: Alias) -> Alias { value }",
        // Any `Shape` at all, which never has a `==`.
        "protocol Shape {}; func normalize(_ value: Shape) -> Shape { value }",
        "protocol Shape {}; struct AnyShape: Shape {}; extension Shape { func normalized() -> AnyShape { .init() } }",
    ])
    func everyForm(source: String) throws {
        let laws = try Self.laws(in: Self.handlers + source)
        #expect(!laws.shown.contains("idempotence") && laws.vetoed["idempotence"] != nil, "\(laws)")
    }

    private static let normalize = "\nfunc normalize(_ value: Item) -> Item { value }"

    @Test("a type that has `==`, or may have it, keeps its law", arguments: [
        "struct Item { static func == (one: Item, other: Item) -> Bool { true } }",
        "struct Item {}; extension Item: Hashable {}",
        "enum Item { case left, right }",
        // The scan knows nothing of these, nor of an `Item` that it didn't read.
        "struct Item: View {}", "class Item: NSObject {}", "@Model class Item {}", "struct Another {}",
    ])
    func benefitOfTheDoubt(item: String) throws {
        let laws = try Self.laws(in: item + Self.normalize)
        #expect(laws.shown.contains("idempotence") && laws.vetoed.isEmpty, "\(laws)")
    }

    @Test("so does one that compares values of another type than it seems to", arguments: [
        "struct Item {}; func normalize<Item>(_ value: Item) -> Item { value }",
        """
        struct Item<Value> {}; extension Item: Equatable where Value: Equatable {}
        func normalize(_ value: Item<Int>) -> Item<Int> { value }
        """,
        // Each of these is the `Item` of what is around it, and not the one at file scope.
        "struct Item {}; struct Tree<Item: Hashable> { func normalize(_ values: [Item]) -> [Item] { values } }",
        """
        struct Item {}
        struct Tree<Item: Hashable> { struct Leaf { func normalize(_ value: Item) -> Item { value } } }
        """,
        """
        struct Item {}; struct Tree<Item: Hashable> { struct Leaf {} }
        extension Tree.Leaf { func normalize(_ value: Item) -> Item { value } }
        """,
        """
        struct Item {}; protocol Column { associatedtype Item: Equatable }
        extension Column { func normalize(_ value: Item) -> Item { value } }
        """,
        """
        struct Item {}; protocol Column { associatedtype Item: Equatable }; protocol Key: Column {}
        struct Name: Key { var item = 0; func normalize(_ value: Item) -> Item { value } }
        """,
        """
        struct Item {}; class Base { struct Item: Equatable {} }
        class Derived: Base { func normalize(_ value: Item) -> Item { value } }
        """,
        // The scan doesn't know what an `Array` or a `Collection` calls `Item`, nor whose `Result` it is.
        "struct Item {}; extension Array where Item: Hashable { func normalize(_ value: [Item]) -> [Item] { value } }",
        "struct Item {}; extension Array { struct Box { func normalize(_ value: Item) -> Item { value } } }",
        "struct Item {}; struct Ring: Collection { func normalize(_ value: Item) -> Item { value } }",
        """
        struct Item {}; struct Result<Value>: Equatable {}
        func normalize(_ value: Result<Item>) -> Result<Item> { value }
        """,
        // Some types that conform to `Shape` can have `==`.
        "protocol Shape {}; extension Shape { func normalized() -> Self { self } }",
        "protocol Shape {}; extension Shape { mutating func normalize() {} }",
        // It is the `AnyShape`s that are compared, not what the function takes.
        """
        protocol Shape {}; struct AnyShape: Shape, Equatable {}; struct Style {}
        extension Shape { func normalized(by style: Style = Style()) -> AnyShape { AnyShape() } }
        """,
    ])
    func otherTypes(source: String) throws {
        let laws = try Self.laws(in: source)
        #expect(laws.shown.contains("idempotence") && laws.vetoed.isEmpty, "\(laws)")
    }

    /// The function means the `Item` of another module.
    @Test("a private type of another file says nothing about its namesake")
    func privateNamesake() throws {
        let laws = try Self.laws(in: "import Core" + Self.normalize, "private struct Item {}")
        #expect(laws.shown.contains("idempotence"), "\(laws)")
    }

    /// They can come from SwiftUI, or be the target's own.
    @Test("a type of another target says nothing about its namesake", arguments: [
        "import SwiftUI", "enum Item { case left, right }", "import SwiftUI\nextension Item { struct Part {} }",
    ])
    func namesakeInAnotherTarget(item: String) throws {
        let package = ["Sources/Core/Item.swift": "struct Item {}", "Package.swift": "// swift-tools-version:6.1\n"]
        let laws = try Self.laws(in: item + Self.normalize, package: package, scanning: "Sources")
        #expect(laws.shown.contains("idempotence") && laws.vetoed.isEmpty, "\(laws)")
    }

    /// `Item` is SwiftUI's here, and `Core` has another name for its own `Part`.
    @Test("nor does an alias of another target")
    func aliasInAnotherTarget() throws {
        let package = [
            "Sources/Core/Item.swift": "struct Part {}; typealias Item = Part",
            "Package.swift": "// swift-tools-version:6.1\n",
        ]
        let laws = try Self.laws(
            in: "import SwiftUI\nstruct Part {}" + Self.normalize, package: package, scanning: "Sources"
        )
        #expect(laws.shown.contains("idempotence") && laws.vetoed.isEmpty, "\(laws)")
        let own = try Self.laws(
            in: "struct Part {}; typealias Item = Part" + Self.normalize, package: package, scanning: "Sources"
        )
        #expect(!own.shown.contains("idempotence") && own.vetoed["idempotence"] != nil, "\(own)")
    }

    @Test("and a target's own type is judged in a scan of them all")
    func ownTypeInScanOfAll() throws {
        let package = ["Sources/Core/Item.swift": "enum Item { case left, right }"]
        let laws = try Self.laws(in: "struct Item {}" + Self.normalize, package: package, scanning: "Sources")
        #expect(!laws.shown.contains("idempotence") && laws.vetoed["idempotence"] != nil, "\(laws)")
    }

    @Test("`==` counts where the tests have it, or a target that they depend on", arguments: [
        ("Tests/DemoTests/Item.swift", true), ("Tests/OtherTests/Item.swift", true),
        ("Sources/Support/Item.swift", true), ("Sources/Apart/Item.swift", false),
    ])
    func equalityInTests(path: String, counts: Bool) throws {
        var package = ["Support", "Apart"].reduce(into: [String: String]()) { files, name in
            files["Sources/\(name)/\(name).swift"] = "import Demo"
        }
        package["Tests/DemoTests/Hand.swift"] = "import Demo"
        package["Tests/OtherTests/Hand.swift"] = "import Demo"
        package[path] = "import Demo\nextension Item: Equatable {}"
        package["Package.swift"] = """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(name: "P", targets: [
                .target(name: "Demo"), .target(name: "Support", dependencies: ["Demo"]),
                .target(name: "Apart", dependencies: ["Demo"]),
                .testTarget(name: "DemoTests", dependencies: ["Demo", "Support"]),
                .testTarget(name: "OtherTests", dependencies: ["Demo"])
            ])
            """
        let laws = try Self.laws(in: "public struct Item {}" + Self.normalize, package: package)
        #expect(laws.shown.contains("idempotence") == counts, "\(laws)")
    }

    /// An Xcode project, or a folder of sources.
    @Test("without a manifest, `==` counts where `--test-dir` says the tests are", arguments: [true, false])
    func equalityInTestsOfProject(isGiven: Bool) throws {
        let laws = try Self.laws(
            in: "struct Item {}" + Self.normalize, package: ["AppTests/Item.swift": "extension Item: Equatable {}"],
            testDirectory: isGiven ? "AppTests" : nil
        )
        #expect(laws.shown.contains("idempotence") == isGiven, "\(laws)")
    }

    /// `round-trip` and `inverse-pair` are the question of #854, and `normal-form` compares two texts.
    @Test("the laws of a pair of functions stay")
    func pairs() throws {
        let laws = try Self.laws(in: """
            struct Item { var run: () -> Void }
            struct Codec {
                static func encode(_ value: Item) -> String { "" }
                static func decode(_ text: String) -> Item { Item { } }
            }
            """)
        #expect(laws.shown.isSuperset(of: ["round-trip", "inverse-pair", "normal-form"]), "\(laws)")
    }

    /// Both are `Tools.normalize(Item)`, and one copy of a suggestion is kept.
    @Test("a type without `==` doesn't take its namesake's law with it")
    func sharedIdentity() throws {
        let tools = "struct Tools { static func normalize(_ value: Item) -> Item { value } }"
        let laws = try Self.laws(in: """
            enum First { struct Item { var run: () -> Void }; \(tools) }
            enum Second { struct Item: Equatable {}; \(tools) }
            """)
        #expect(laws.shown.contains("idempotence"), "\(laws)")
    }
}
