@testable import SwiftInferCLI
import Testing

/// Accept over a type inside another one, for the laws that come with a second function, a constant or a
/// key path. `RecursiveWrittenFilesMeasuredTests` compiles one of each.
@Suite("Accept writes the laws of two functions over nested types")
struct NestedLawKindsTests {

    // MARK: - Identity element

    @Test("an identity element is written on the type that declares it", arguments: [
        ("public static let identity: Item = Item(n: 0)", "", "Shop.identity"),
        ("", "public static let empty: Item = Item(n: 0)", "Shop.Item.empty"),
    ])
    func identityOwner(inShop: String, inItem: String, written: String) throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Shop { public struct Item: Equatable { let n: Int; \(inItem) }
                \(inShop)
                public static func combine(_ a: Item, _ b: Item) -> Item { a } }
            """)
        #expect(accepted.files.contains("ShopCombineIdentityElementTests.swift"), "\(accepted)")
        #expect(accepted.text.contains("Shop.combine(value, \(written)) == value"), "\(accepted)")
        #expect(accepted.text.matches(of: /[^.\w]Item\b[^(]/).isEmpty, "\(accepted)")
    }

    /// `Zeroed.empty` wouldn't compile.
    @Test("a constant of a protocol is written on the type that conforms to it", arguments: [
        "public protocol Zeroed {}; extension Shop.Item: Zeroed {}; extension Zeroed "
            + "{ static var empty: Shop.Item { Shop.Item(n: 0) } }",
        "public protocol Zeroed {}; extension Shop.Item: Zeroed {}; extension Zeroed where Self == Shop.Item "
            + "{ static var empty: Shop.Item { Shop.Item(n: 0) } }",
    ])
    func identityOnTypeItself(owner: String) throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Shop { public struct Item: Equatable { let n: Int }
                public static func combine(_ a: Shop.Item, _ b: Shop.Item) -> Shop.Item { a } }
            \(owner)
            """)
        #expect(accepted.text.contains("Shop.combine(value, Shop.Item.empty) == value"), "\(accepted)")
    }

    @Test("a law over a function on the main actor hops to it")
    func mainActor() throws {
        let accepted = try AcceptedFiles.accept("""
            @MainActor public struct Shop {
                public struct Item: Equatable, Sendable { let n: Int; var isOK: Bool { true } }
                public static let identity: Item = Item(n: 0)
                public static func combine(_ a: Item, _ b: Item) -> Item { a }
                @CheckProperty(.preservesInvariant(\\.isOK)) public static func adjust(_ a: Item) -> Item { a } }
            """)
        let text = accepted.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(text.contains("await MainActor.run { Shop.combine(value, Shop.identity)"), "\(accepted)")
        #expect(text.contains("await MainActor.run { !value[keyPath: \\"), "\(accepted)")
    }

    /// `Array.identity` and `Box.identity` leave out what the type is of.
    @Test("a constant of an extended or generic type is written on the operand's type", arguments: [
        ("extension Array", "[Int]"),
        ("public struct Box<T: Equatable & Sendable>: Equatable, Sendable { let x: T }; extension Box", "Box<Int>"),
    ])
    func identityOfGenericType(declaration: String, type: String) throws {
        let accepted = try AcceptedFiles.accept("""
            \(declaration) { public static var identity: \(type) { make() } }
            public func combine(_ a: \(type), _ b: \(type)) -> \(type) { a }
            """)
        #expect(accepted.text.contains("combine(value, \(type).identity) == value"), "\(accepted)")
    }

    /// Both are written `Self`, which means `Coin` in one place and `Zero` in the other.
    @Test("a constant that a protocol gives its types is paired with their functions, and with no others")
    func identityOfProtocol() throws {
        let accepted = try AcceptedFiles.accept("""
            public protocol Zero {}
            extension Zero { public static var identity: Self { make() } }
            extension AdditiveArithmetic { public static var empty: Self { zero } }
            public struct Shop { public struct Coin: Equatable, Sendable, Zero { let n: Int
                public static func combine(_ a: Self, _ b: Self) -> Self { a } } }
            public struct Bill: Equatable, Sendable { let n: Int
                public static func merge(_ a: Self, _ b: Self) -> Self { a } }
            public struct Score: Numeric { let n: Int
                public static func join(_ a: Self, _ b: Self) -> Self { a } }
            """)
        #expect(accepted.files.filter { $0.contains("IdentityElement") } == [
            "ScoreJoinIdentityElementTests.swift", "ShopCoinCombineIdentityElementTests.swift",
        ], "\(accepted)")
        #expect(accepted.text.contains("(value, Shop.Coin.identity) == value"), "\(accepted)")
        #expect(accepted.text.contains("(value, Score.empty) == value"), "\(accepted)")
    }

    /// Discovery pairs a function with a constant by the text of their types, and both are written `Item`.
    @Test("a constant of another type with the same short name is not paired, and hides no other")
    func identityOfNamesake() throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Shop { public struct Item: Equatable { let n: Int
                public static let empty: Item = Item(n: 0) } }
            public struct Item: Equatable { let s: String; public static let empty: Item = Item(s: "") }
            public func combine(_ a: Item, _ b: Item) -> Item { a }
            public struct Depot { public struct Coin: Equatable { let n: Int }
                public static func combine(_ a: Coin, _ b: Coin) -> Coin { a } }
            public struct Mint { public struct Coin: Equatable { let s: String }
                public static let identity: Coin = Coin(s: "") }
            """)
        let written = accepted.files.filter { $0.contains("IdentityElement") }
        #expect(written == ["CombineIdentityElementTests.swift"], "\(accepted)")
        #expect(accepted.text.contains("combine(value, Item.empty) == value"), "\(accepted)")
    }

    /// Both are the same suggestion to discovery, because its identity holds the names as written.
    @Test("of two constants with one short name, the one at file scope is kept")
    func identityOfTwoNamesakes() throws {
        let members = "public static let zero: Money = Money(n: 0)\n"
            + "public static func + (a: Money, b: Money) -> Money { a } }"
        let accepted = try AcceptedFiles.accept(
            "public struct Cart { public struct Money: Equatable { let n: Int\n\(members) }",
            "public struct Money: Equatable { let n: Int\n\(members)"
        )
        let written = accepted.files.filter { $0.contains("IdentityElement") }
        #expect(written == ["MoneyPlusIdentityElementTests.swift"], "\(accepted)")
        #expect(accepted.text.contains("(value + Money.zero) == value"), "\(accepted)")
    }

    // MARK: - Invariant preservation

    @Test("a key path that names its type is named in full, and gives the test a valid name", arguments: [
        (#"\.isOK"#, #"value[keyPath: \.isOK]"#, "adjust_preservesInvariant_isOK"),
        (#"\Item.isOK"#, #"value[keyPath: \Shop.Item.isOK]"#, "adjust_preservesInvariant_Shop_Item_isOK"),
    ])
    func keyPath(written: String, use: String, name: String) throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Shop { public struct Item { let n: Int; var isOK: Bool { true } }
                @CheckProperty(.preservesInvariant(\(written)))
                public static func adjust(_ a: Item) -> Item { a } }
            """)
        #expect(accepted.text.contains(use), "\(accepted)")
        #expect(accepted.text.contains("func \(name)()"), "\(accepted)")
        #expect(accepted.text.contains("Shop.adjust(value)"), "\(accepted)")
    }

    @Test("an invariant of a method without parameters is tested on its receiver")
    func invariantOfReceiver() throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Shop { public struct Item { let n: Int; var isOK: Bool { true }
                @CheckProperty(.preservesInvariant(\\.isOK)) public func adjusted() -> Item { self } } }
            """)
        #expect(accepted.text.contains("value.adjusted()[keyPath: \\.isOK]"), "\(accepted)")
        #expect(accepted.text.contains("Shop.Item(n: "), "\(accepted)")
    }

    // MARK: - Inverse pair

    /// Discovery offers the pair when it can't tell that the type is `Equatable`, as for `Shop.Item`.
    @Test("an inverse pair gets the generator that the scan can derive")
    func inversePairGenerator() throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Shop { public struct Item: Equatable { let n: Int } }
            public func wind(_ a: Shop.Item) -> Shop.Item { a }
            public func unwind(_ a: Shop.Item) -> Shop.Item { a }
            """)
        #expect(accepted.files.contains { $0.contains("InversePair") }, "\(accepted)")
        #expect(!accepted.text.contains("Item.gen()"), "\(accepted)")
        let isolated = try AcceptedFiles.accept("""
            public struct Shop { public struct Item: Equatable { let n: Int } }
            @MainActor public func wind(_ a: Shop.Item) -> Shop.Item { a }
            @MainActor public func unwind(_ a: Shop.Item) -> Shop.Item { a }
            """)
        #expect(isolated.text.contains("await MainActor.run { unwind(wind(value)) == value }"), "\(isolated)")
    }

    // MARK: - `==`

    @Test("a law that compares results is written only if the type may have `==`", arguments: [
        ("struct Item", false), ("struct Item: Equatable", true), ("struct Item: Unknown", true),
        ("enum Item { case a }; struct Other", true),
    ])
    func equality(declaration: String, isWritten: Bool) throws {
        let members = declaration.hasPrefix("enum") ? "" : "let n: Int"
        let accepted = try AcceptedFiles.accept("""
            public func wind(_ a: Shop.Item) -> Shop.Item { a }
            public func unwind(_ a: Shop.Item) -> Shop.Item { a }
            public struct Shop { public \(declaration) { \(members) }
                public static let identity: Item = make()
                public static func merge(_ a: Item, _ b: Item) -> Item { a }
                public static func union(_ a: Item, _ b: Item) -> Item { a }
                public static func encode(_ a: Item) -> String { "" }
                public static func decode(_ a: String) -> Item { make() } }
            """)
        for kind in [
            "Commutativity", "Associativity", "IdentityElement", "InversePair", "EncodeDecodeRoundTrip",
            "UnionBinaryIdempotence",
        ] {
            #expect(accepted.files.contains { $0.contains(kind) } == isWritten, "\(kind): \(accepted)")
        }
    }

    /// Each is `Equatable` in a way that no clause of the scan spells out, except the last.
    @Test("a type may be `Equatable` by other means", arguments: [
        ("struct Token: Vendor.Token", "", true),
        ("struct Token: Marked", "func == <T>(l: T, r: T) -> Bool where T: Marked { true }", true),
        ("struct Token: Marked", "func == (l: some Marked, r: some Marked) -> Bool { true }", true),
        ("struct Token: Marked", "func == (l: any Marked, r: any Marked) -> Bool { true }", true),
        ("struct Token", "extension Vendor.Token: Equatable {}", false),
        ("struct Token: Marked", "", false),
        ("struct Token: Marked", "public struct Other {}; func == (l: Other, r: Other) -> Bool { true }", false),
    ])
    func otherEquality(declaration: String, beside: String, isWritten: Bool) throws {
        let accepted = try AcceptedFiles.accept("""
            public protocol Marked {}
            public \(declaration) { let n: Int }
            \(beside)
            public func merge(_ a: Token, _ b: Token) -> Token { a }
            """)
        #expect(accepted.files.contains("MergeCommutativityTests.swift") == isWritten, "\(accepted)")
    }

    @Test("a top-level type of an unknown protocol keeps the law of its own method")
    func receiverOfUnknownProtocol() throws {
        let accepted = try AcceptedFiles.accept(
            "public struct Item: Unknown { let n: Int; public func normalized() -> Item { self } }"
        )
        #expect(accepted.files.contains("ItemNormalizedIdempotenceTests.swift"), "\(accepted)")
    }
}
