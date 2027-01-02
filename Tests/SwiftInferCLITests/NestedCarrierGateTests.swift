import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// Which tests accept writes for a type declared inside another one. Shapes are keyed `Outer.Item`, the
/// conformance index `Item`, and a signature inside `Outer` says `Item`, so a gate that compares the
/// spellings as they come gets both answers wrong. Each source goes through `discover` for that reason.
@Suite("Accept judges a nested type by its own conformances")
struct NestedCarrierGateTests {

    private static let normalize = "public func normalize(_ item: Outer.Item) -> Outer.Item { item }\n"

    private static let equatable: [[String]] = [
        ["public struct Outer { public struct Item: Equatable { let count: Int } }"],
        ["public struct Outer {}; extension Outer { public struct Item: Hashable { let count: Int } }"],
        ["public struct Outer { public struct Item { let count: Int } }", "extension Outer.Item: Equatable {}"],
        ["public struct Outer { public enum Item { case on, off } }"],
        ["public struct Outer { public protocol Key: Hashable {}; public struct Item: Key { let count: Int } }"],
        ["public struct Outer { public struct Item: Sendable & Swift.Equatable { let count: Int } }"],
        [
            "public struct Outer { public struct Item { let count: Int } }",
            "typealias Item = Outer.Item; extension Item: Equatable {}",
        ],
        // The alias still leads to its type when another type is called that too.
        [
            "public struct Outer { public struct Item { let count: Int } }",
            "typealias Item = Outer.Item; extension Item: Equatable {}; struct Other { struct Item {} }",
        ],
        // The scan can't rule these out, and each of them compiles.
        ["public struct Outer { public struct Item: AdditiveArithmetic { let count: Int } }"],
        [
            "public struct Outer { public struct Item: Demo.Key { let count: Int } }",
            "public protocol Key: Hashable {}",
        ],
        ["public struct Outer { public struct Item: Key { let count: Int } }", "typealias Key = Hashable & Sendable"],
        ["public struct Outer { typealias Key = Hashable & Sendable; public struct Item: Key { let count: Int } }"],
        [
            "public struct Outer { public struct Item { let count: Int\n"
                + "public static func == (lhs: Item, rhs: Item) -> Bool { lhs.count == rhs.count } } }",
        ],
        [
            "public struct Outer { public struct Item { let count: Int }; public typealias Other = Item }",
            "extension Outer.Other: Equatable {}",
        ],
        [
            "public enum Outer { public struct Item { let count: Int } }; typealias Current = Outer",
            "extension Current.Item: Equatable {}",
        ],
        // A nested alias of that name changes nothing for the one at file scope.
        [
            "public struct Outer { public struct Item { let count: Int } }; typealias Item = Outer.Item",
            "extension Item: Equatable {}; enum Theme { typealias Item = Int }",
        ],
        [
            "public protocol Ranked where Self: Equatable {}",
            "public struct Outer { public struct Item: Ranked { let count: Int } }",
        ],
        // `==` comes from what it inherits from, or from an extension of its alias.
        [
            "public struct Outer { public final class Item: Base {} }",
            "public class Base { public static func == (lhs: Base, rhs: Base) -> Bool { lhs === rhs } }",
        ],
        [
            "public protocol Entity {}; public struct Outer { public struct Item: Entity { let count: Int } }",
            "extension Entity { public static func == (lhs: Self, rhs: Self) -> Bool { true } }",
        ],
        [
            "public protocol Entity {}; public struct Outer { public struct Item: Entity { let count: Int } }",
            "public func == <T: Entity & Sendable>(lhs: T, rhs: T) -> Bool { true }",
        ],
        [
            "public struct Outer { public struct Item { let count: Int } }; typealias Item = Outer.Item",
            "extension Item { public static func == (lhs: Item, rhs: Item) -> Bool { true } }",
        ],
    ]

    @Test("an Equatable nested type gets its idempotence test, wherever the conformance is", arguments: equatable)
    func equatableNestedType(declaration: [String]) throws {
        let others = declaration.dropFirst().joined()
        let accepted = try AcceptedFiles.accept(declaration[0] + "\n" + Self.normalize, others)
        #expect(accepted.files == ["NormalizeIdempotenceTests.swift"], "\(accepted)")
    }

    private static let unequatable: [String] = [
        "public struct Outer { public struct Item { let count: Int } }\n\(normalize)",
        "public struct Outer { public struct Item {}; public static func normalize(_ item: Item) -> Item { item } }",
        "public struct Outer { public struct Item { public static func normalize(_ item: Self) -> Self { item } } }",
        // A protocol of the scan that has nothing to do with `==`, and two that the scan can't see.
        "public struct Outer { public protocol Plain {}; public struct Item: Plain {} }\n\(normalize)",
        "public struct Outer { public struct Item: Codable, Sendable {} }\n\(normalize)",
        "public protocol Holder where Part: Equatable { associatedtype Part }\n"
            + "public struct Outer { public struct Item: Holder { public typealias Part = Int } }\n\(normalize)",
    ]

    /// `discover` asks the same gate, so there is nothing to accept.
    @Test("a nested type with no `==` gets none, however the signature spells it", arguments: unequatable)
    func unequatableNestedType(source: String) throws {
        let accepted = try AcceptedFiles.accept(source)
        #expect(accepted.files.isEmpty, "\(accepted)")
        let laws = try IncomparableResultsTests.laws(in: source)
        #expect(!laws.shown.contains("idempotence"), "\(laws)")
        #expect(laws.vetoed["idempotence"]?.contains("which no scanned declaration makes Equatable") == true)
    }

    /// `Item: Equatable` in one type says nothing about the `Item` of another.
    @Test("a namesake's conformance is not borrowed", arguments: [
        "public struct Other { public struct Item: Equatable { let count: Int } }",
        "public struct Item: Equatable { let count: Int }",
    ])
    func namesake(other: String) throws {
        let accepted = try AcceptedFiles.accept(
            "public struct Outer { public struct Item { let count: Int } }\n" + Self.normalize, other
        )
        #expect(accepted.files.isEmpty, "\(accepted)")
    }

    /// `Duration` is only an alias inside `Theme`, so the extension is the standard library's. And `Outer.Other`
    /// is `Outer.Item`, not the `Item` of the file scope.
    @Test("a nested alias lends no conformance to an unrelated type", arguments: [
        "enum Theme { typealias Duration = Item }; protocol Marked: Equatable {}; extension Duration: Marked {}",
        "enum Outer { struct Item {}; typealias Other = Item }; extension Outer.Other: Equatable {}",
    ])
    func nestedAlias(other: String) throws {
        let accepted = try AcceptedFiles.accept(
            "public struct Item { let count: Int }; public func normalize(_ item: Item) -> Item { item }", other
        )
        #expect(accepted.files.isEmpty, "\(accepted)")
    }

    @Test("a top-level type conforms through a file-scope alias of a nested protocol")
    func aliasOfNestedProtocol() throws {
        let accepted = try AcceptedFiles.accept("""
            public enum Outer { public protocol Key: Hashable {} }; public typealias Key = Outer.Key
            public struct Item: Key { let count: Int }; public func normalize(_ item: Item) -> Item { item }
            """)
        #expect(accepted.files == ["NormalizeIdempotenceTests.swift"], "\(accepted)")
    }

    /// Neither can be named where the test is, and the function takes the top-level `Item`.
    @Test("a type that the function can't see hides nothing", arguments: [
        "extension Outer { private struct Item { let other: Int } }",
        "private extension Outer { struct Item: Equatable { let other: Int } }",
        "extension Outer { static var total: Int { struct Item: Equatable { let other: Int }; return 0 } }",
        "extension Outer { init(from text: String) { struct Item { let other: Int } } }",
        "extension Outer { static let total: Int = { struct Item { let other: Int }; return 0 }() }",
    ])
    func unseenType(other: String) throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Item: Equatable { let count: Int }
            public struct Outer { public static func normalize(_ item: Item) -> Item { item } }
            """, other)
        #expect(accepted.files == ["OuterNormalizeIdempotenceTests.swift"], "\(accepted)")
        #expect(accepted.text.contains("(value: Item)"), "\(accepted)")
    }

    @Test("a nested type is ordered by its own conformance too", arguments: [
        ("Comparable", "", ["ScoreMonotonicityTests.swift"]),
        ("Equatable", "", []),
        ("Equatable", "public struct Other { public struct Rank: Comparable { let level: Int } }", []),
        ("Equatable", "extension Outer.Rank: Comparable {}", ["ScoreMonotonicityTests.swift"]),
        // A protocol of another module may refine `Comparable`.
        ("Ordered", "", ["ScoreMonotonicityTests.swift"]),
    ])
    func orderedNestedType(clause: String, other: String, files: [String]) throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Outer { public struct Rank: \(clause) { let level: Int
                public static func < (lhs: Rank, rhs: Rank) -> Bool { lhs.level < rhs.level } } }
            public func score(_ rank: Outer.Rank) -> Int { rank.level }
            """, other)
        #expect(accepted.files.filter { $0.contains("Monotonicity") } == files, "\(accepted)")
    }

    /// Inside `Outer` the signature says `Item` or `Self`, and a test file knows neither.
    @Test("a test names a nested type in full, however the signature spells it", arguments: [
        "static func normalize(_ item: Item) -> Item { item }",
        "static func merge(_ lhs: Item, _ rhs: Item) -> Item { lhs }",
        "static func normalize(_ items: [Item]) -> [Item] { items }",
    ], ["Equatable", "Equatable, Codable"])
    func namedInFull(function: String, clause: String) throws {
        let accepted = try AcceptedFiles.accept(
            "public struct Outer { public struct Item: \(clause) { let count: Int }\npublic \(function) }"
        )
        #expect(!accepted.files.isEmpty, "\(accepted)")
        #expect(accepted.text.contains("Outer.Item(count: $0)"), "\(accepted)")
        #expect(accepted.text.matches(of: /[^.\w]Item\b/).isEmpty, "\(accepted)")
        #expect(!accepted.text.contains("TODO") && !accepted.text.contains("scaffold"), "\(accepted)")
    }

    @Test("a nested type in another file is found", arguments: ["", "public "])
    func otherFile(access: String) throws {
        let accepted = try AcceptedFiles.accept(
            "public struct Outer { public static func normalize(_ item: Item) -> Item { item } }",
            "extension Outer { \(access)struct Item: Equatable { let count: Int } }"
        )
        #expect(accepted.text.contains("(value: Outer.Item)"), "\(accepted)")
    }

    /// `extension Outer.Inner` doesn't see `Outer.Key`, so the clause means the other one.
    @Test("a clause is read in the scope of its extension")
    func clauseInExtension() throws {
        let accepted = try AcceptedFiles.accept("""
            public enum Outer { public enum Inner {}; protocol Key {} }; public protocol Key: Hashable {}
            extension Outer.Inner { public struct Item: Key { let count: Int }
                public static func normalize(_ item: Item) -> Item { item } }
            """)
        #expect(accepted.files.contains { $0.hasSuffix("NormalizeIdempotenceTests.swift") }, "\(accepted)")
    }

    @Test("`Self` as an operand is the declaring type")
    func selfOperand() throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Outer { public struct Item: Equatable { let count: Int
                public func union(_ other: Self) -> Self { self } } }
            """)
        #expect(accepted.files.contains { $0.contains("Commutativity") }, "\(accepted)")
        #expect(accepted.text.matches(of: /: Self\b|Self\.gen/).isEmpty, "\(accepted)")
    }

    /// An extension can name the type through its module, and the type may be another module's.
    @Test("a conformance written elsewhere costs no test", arguments: [
        "public struct Item { public static func merge(_ a: Item, _ b: Item) -> Item { a }; "
            + "public func normalized() -> Item { self } }; extension Demo.Item: Equatable {}",
        "public struct Item { public func normalized() -> Item { self } }; extension Demo.Item: Equatable {}",
        "extension URL { static func gen() -> Int { 0 }; public func normalized() -> URL { self } }",
    ])
    func unplacedConformance(source: String) throws {
        let accepted = try AcceptedFiles.accept(source)
        #expect(accepted.files.contains { $0.hasSuffix("IdempotenceTests.swift") }, "\(accepted)")
    }

    /// The guard says `Money` as its own file does, and the test has to say `Shapes.Money`.
    @Test("a guard's own words name a nested type in full")
    func guardOverNestedType() throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Shapes { public struct Money: Equatable { public let cents: Int }
                public static func money(_ cents: Int) -> Money {
                    guard cents > 0 else { return Money(cents: 0) }
                    return Money(cents: cents)
                } }
            """)
        #expect(accepted.text.contains("== Shapes.Money(cents: 0)"), "\(accepted)")
    }
}
