@testable import SwiftInferCLI
import Testing

/// Laws read in a hand-written test, over a type inside another one.
@Suite("Accept writes a test's own law for the function the test calls")
struct NestedLiftedLawTests {

    private static let shop = """
        public struct Shop { public init() {}
            public struct Item: Equatable { let n: Int
                public func fold(_ other: Item) -> Item { self }
                public func packed() -> Packed { Packed(text: "") } }
            public struct Packed: Equatable { let text: String
                public func opened() -> Item { Item(n: 0) } }
            public static func stir(_ a: Item, with b: Item) -> Item { a }
            public static func neat(_ a: Item) -> Item { a }
            public static func neatOrThrow(_ a: Item) throws -> Item { a }
            public static func stir(_ a: Int, with b: Int) -> Int { a }
            public static func tint(_ a: Item, shade: Int = 1) -> Item { a }
            public static func flip(_ a: Item) -> Item { a }
            public static func rub(_ a: Item, hard: Bool = false) -> Item { a }
            public static func rub(_ a: Int, hard: Bool = false) -> Int { a }
            public static func enwrap(_ a: Item, n: Int = 1) -> Packed { Packed(text: "") }
            public static func enwrap(_ a: Int, n: Int = 1) -> Packed { Packed(text: "") }
            public static func open(_ a: Packed, n: Int = 1) -> Item { Item(n: 0) }
            public static func open(_ a: Int, n: Int = 1) -> Item { Item(n: 0) }
            public static func near(_ a: Item, _ b: Item) -> Int { 0 }
            public static func enfold(_ a: Item) -> Packed { Packed(text: "") }
            public static func unfold(_ a: Packed) -> Item { Item(n: 0) } }
        public func gauge(_ a: Shop.Item, _ b: Shop.Item) -> Int { 0 }
        public func total(_ a: [Int], _ b: [Int]) -> Int { 0 }
        public struct Codec { public func pack(_ a: Int) -> String { "" }
            public func unpack(_ a: String) -> Int { 0 } }
        public struct Route { public func commonPrefix(with other: Route) -> Route { self }
            public func overlaps(_ other: Route) -> Bool { true } }
        public func stack(_ a: [Int], _ b: [Int]) -> Int { 0 }
        public func stack(_ a: [String], _ b: [String]) -> Int { 0 }
        public struct Depot { public struct Item: Equatable { let s: String } }
        """

    /// Reading a package's manifest takes a second or more, so the laws share one package.
    private static func accept(
        _ laws: [String], over sources: String, setup: String = "let x = Shop.Item(n: 3); let y = Shop.Item(n: 4)"
    ) throws -> AcceptedFiles {
        let tests = laws.enumerated().map { "@Test func law\($0.offset)() { \(setup); #expect(\($0.element)) }" }
        return try AcceptedFiles.accept(sources, handWritten: tests.joined(separator: "\n"))
    }

    @Test("the call is written with its type and labels")
    func call() throws {
        let laws = [
            ("Shop.stir(x, with: y) == Shop.stir(y, with: x)", "Shop.stir(pair.0, with: pair.1)"),
            ("x.fold(y) == y.fold(x)", "pair.0.fold(pair.1)"),
            ("Shop.neat(Shop.neat(x)) == Shop.neat(x)", "Shop.neat(Shop.neat(value))"),
            ("Shop.unfold(Shop.enfold(x)) == x", "Shop.unfold(Shop.enfold(value)) == value"),
            ("x.packed().opened() == x", "value.packed().opened() == value"),
            ("Demo.Shop.rub(Demo.Shop.rub(x)) == Demo.Shop.rub(x)", "Shop.rub(Shop.rub(value)) == Shop.rub(value)"),
            ("Shop.tint(Shop.tint(x)) == Shop.tint(x)", "Shop.tint(Shop.tint(value)) == Shop.tint(value)"),
            ("Shop.flip(Shop.flip(x)) == x", "Shop.flip(Shop.flip(value)) == value"),
            ("Shop.open(Shop.enwrap(x)) == x", "Shop.open(Shop.enwrap(value)) == value"),
            ("Demo.gauge(x, y) == Demo.gauge(y, x)", "gauge(pair.0, pair.1) == gauge(pair.1, pair.0)"),
        ]
        let accepted = try Self.accept(laws.map(\.0), over: Self.shop)
        for (law, written) in laws { #expect(accepted.text.contains(written), "\(law): \(accepted)") }
        #expect(accepted.text.contains("// Source: Tests/DemoTests/Hand.swift"), "\(accepted)")
        #expect(accepted.text.matches(of: /[^.\w](Item|Packed)\b/).isEmpty, "\(accepted)")
        #expect(!accepted.text.contains(".gen()"), "\(accepted)")
    }

    @Test("a throwing function is turned down as it is without a test")
    func throwing() throws {
        let accepted = try AcceptedFiles.accept(Self.shop, handWritten: """
            @Test func law() throws { let x = Shop.Item(n: 3)
                #expect(try Shop.neatOrThrow(Shop.neatOrThrow(x)) == Shop.neatOrThrow(x)) }
            """)
        #expect(!accepted.files.contains { $0.contains("Lifted") }, "\(accepted)")
        #expect(accepted.notes.contains("neatOrThrow(_:) is `throws`"), "\(accepted)")
    }

    /// One wrong file keeps the whole test target from building.
    @Test("a call that can't be told is turned down with a note")
    func unfound() throws {
        let laws = [
            "x.fold(y) == y.fold(x)", "Hand.mix(x, y) == Hand.mix(y, x)",
            "self.stir(x, with: y) == self.stir(y, with: x)", "rot.unpack(rot.pack(n)) == n",
            "a.commonPrefix(with: b) == b.commonPrefix(with: a)", "Hand.open(Shop.enwrap(item)) == item",
            "Shop.near(other, another) == Shop.near(another, other)",
            // The first is a method of the test's suite, and the second a function inside each test.
            "law0(n, m) == law0(m, n)", "local(n, m) == local(m, n)",
            "stack(few, many) == stack(many, few)", "low.overlaps(high) == high.overlaps(low)",
        ]
        let accepted = try Self.accept(laws, over: Self.shop, setup: """
            func local(_ a: Int, _ b: Int) -> Int { a * b }
            let x: Set<Int> = [1]; let y: Set<Int> = [2]; let rot = Rot(); let n: Int = 12; let m: Int = 3
            let a = "abc"; let b = "abd"; let item = Shop.Item(n: 1)
            let few = Array(1...3); let many = Array(1...9); let low = 1...3; let high = 2...5
            let other = Depot.Item(s: ""); let another = Depot.Item(s: "a")
            """)
        #expect(!accepted.files.contains { $0.contains("Lifted") }, "\(accepted)")
        for callee in [
            "x.fold", "Hand.mix", "self.stir", "rot.pack", "a.commonPrefix", "Hand.open", "Shop.near", "law0", "local",
            "stack", "low.overlaps",
        ] {
            #expect(accepted.notes.contains("the test calls `\(callee)`"), "\(accepted)")
        }
    }

    /// The scan has a `tint` too, but the test's own is a free function.
    @Test("the test's own free function keeps its name and the type of its value")
    func helperOfTheTest() throws {
        let laws = ["tint(tint(x)) == tint(x)", "near(x, y) == near(y, x)"]
        let accepted = try Self.accept(
            laws, over: Self.shop, setup: #"let x = Shop.Packed(text: ""); let y = Shop.Packed(text: "a")"#
        )
        #expect(accepted.text.contains("(value: Shop.Packed) in tint(tint(value)) == tint(value)"), "\(accepted)")
        #expect(accepted.text.contains("near(pair.0, pair.1) == near(pair.1, pair.0)"), "\(accepted)")
        // Both draw what the test uses, though the scan's `near` takes `Shop.Item`.
        #expect(accepted.text.components(separatedBy: ".map { Shop.Packed(text: $0) }").count == 3, "\(accepted)")
        #expect(!accepted.text.contains("Item.gen()"), "\(accepted)")
    }

    /// `Array.gen()` and `C.gen()` wouldn't compile.
    @Test("the function's own spelling of a type is used, and not the test's")
    func spelling() throws {
        for call in ["total", "Demo.total"] {
            let arrays = try Self.accept(
                ["\(call)(x, y) == \(call)(y, x)"], over: Self.shop,
                setup: "let x = Array(1...3); let y = Array(1...2)"
            )
            #expect(arrays.text.contains("total(pair.0, pair.1) == total(pair.1, pair.0)"), "\(arrays)")
            #expect(!arrays.text.contains(".gen()"), "\(arrays)")
        }
        let alias = try Self.accept(
            ["gauge(A, B) == gauge(B, A)", "A.fold(B) == B.fold(A)"], over: Self.shop,
            setup: "typealias Item = Shop.Item; let A = Item(n: 1); let B = Item(n: 2)"
        )
        #expect(alias.files.filter { $0.contains("Lifted") }.count == 2, "\(alias)")
        #expect(alias.text.contains("pair.0.fold(pair.1)") && !alias.text.contains(".gen()"), "\(alias)")
    }

    /// It compares results and not values.
    @Test("a law that a test states needs no `Equatable` in the sources")
    func statedByTest() throws {
        let laws = ["Shop.near(x, y) == Shop.near(y, x)", "Shop.trim(Shop.trim(line)) == Shop.trim(line)"]
        let accepted = try Self.accept(laws, over: """
            public struct Shop { public struct Spot { let n: Int }
                public struct Line: Equatable { let n: Int }
                public static func near(_ a: Spot, _ b: Spot) -> Bool { true }
                public static func trim(_ a: Line) -> Line { a } }
            public func trim(_ a: Shop.Spot) -> Shop.Spot { a }
            """, setup: "let x = Shop.Spot(n: 3); let y = Shop.Spot(n: 4); let line = Shop.Line(n: 1)")
        #expect(accepted.files.contains("Law0LiftedCommutativityTests.swift"), "\(accepted)")
        // The test compares `Line`s, so it says nothing about the other `trim`.
        #expect(accepted.files.contains("ShopTrimIdempotenceTests.swift"), "\(accepted)")
        #expect(!accepted.files.contains("TrimIdempotenceTests.swift"), "\(accepted)")
    }

    @Test("a type that the test target makes `Equatable` is compared")
    func equatableInTests() throws {
        let types = ["Spot", "Dot", "Slot", "Jot", "Blot", "Clot", "Knot", "Plot"]
        let functions = types.map { type in
            "public struct \(type) { let n: Int }\n"
                + "public static func merge(_ a: \(type), _ b: \(type)) -> \(type) { a }"
        }
        let source = "public struct Shop { \(functions.joined(separator: "\n")) }"
        let accepted = try AcceptedFiles.accept(source, handWritten: """
            }
            extension Shop.Spot: @retroactive Equatable {}
            func == (a: Shop.Dot, b: Shop.Dot) -> Bool { true }
            private func == (a: Shop.Blot, b: Shop.Blot) -> Bool { true }
            protocol Snapshotted: Marked, Equatable {}
            protocol Marked: Sendable {}
            extension Shop.Slot: Snapshotted { static func check() {} }
            typealias Shortcut = Shop.Jot
            extension Shortcut: @retroactive Swift.Equatable {}
            extension Shop.Plot: Marked, CustomTestStringConvertible {}
            extension Shop.Clot: CustomStringConvertible { var description: String { "" }
            """)
        let compared = types.filter { accepted.text.contains("Shop.\($0)(n: $0) }") }
        #expect(compared == ["Spot", "Dot", "Slot", "Jot"], "\(accepted)")
    }

    /// The first `stir` of the scan is the one in `Depot`.
    @Test("a namesake in another type is not mistaken for the function")
    func namesake() throws {
        let accepted = try AcceptedFiles.accept(
            "public struct Depot { public struct Item: Equatable { let s: String }\n"
                + "public static func stir(_ a: Item, with b: Item) -> Item { a } }",
            Self.shop,
            handWritten: """
                @Test func law() { let x = Shop.Item(n: 3); let y = Shop.Item(n: 4)
                    #expect(Shop.stir(x, with: y) == Shop.stir(y, with: x)) }
                """
        )
        #expect(accepted.text.contains("Shop.stir(pair.0, with: pair.1)"), "\(accepted)")
        #expect(!accepted.text.contains("Depot"), "\(accepted)")
    }
}
