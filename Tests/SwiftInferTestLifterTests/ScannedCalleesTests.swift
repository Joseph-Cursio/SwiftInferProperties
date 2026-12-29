import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
@testable import SwiftInferTestLifter
import SwiftParser
import SwiftSyntax
import Testing

@Suite("The function that a call in a test means")
struct ScannedCalleesTests {

    private static let source = """
        func wash(_ a: Car) -> Car { a }
        struct Shop {
            struct Item { func tidy() -> Item { self }; func fold(_ other: Item) -> Item { self }
                func packed() -> Int { 0 }; func meld(_ other: Self) -> Self { self }
                mutating func fold(_ other: Box) {} }
            struct Box { func tidy() -> Box { self } }
            typealias Thing = Item
            static func neat(_ a: Item) -> Item { a }
            static func neat(_ a: Box) -> Box { a }
            static func neat(only a: Item) -> Item { a }
            static func size(_ a: Item) -> Int { 0 }
            static func size(_ a: Box) -> Int { 0 }
            static func wash(_ a: Item) -> Item { a }
            static func maybe(_ a: Item?) -> Item? { a }
            static func each(_ a: [Item]) -> [Item] { a }
            static func paint(_ a: Item, in color: Int = 0, _ coats: Int = 1) -> Item { a }
            static func paint(_ a: Item, thickly: Bool) -> Item { a }
            static func same<T>(_ a: T) -> T { a }
            func rinse(_ a: Item) -> Item { a }
            func polish(_ a: Thing) -> Item { a }
        }
        typealias Store = Shop
        struct Crate<T> { static func seal(_ a: Int) -> Int { a } }
        extension Store { static func rake(_ a: Item) -> Item { a }
            static func cut(_ a: Item, by n: Int) -> Item { a }
            static func tag(_ a: Item) -> Item { a }; static func tag(_ a: Item, n: Int = 1) -> String { "" }
            static func glow(_ a: some Equatable) -> Int { 0 }; static func glint(_ a: any Equatable) -> Int { 0 }
            static func lid(_ a: Crate<Int>) -> Int { 0 }; static func hue(_ a: Token) -> Int { 0 } }
        class Pet {}
        class Cat: Pet {}
        typealias Name = String
        func feed(_ a: Pet) -> Int { 0 }
        func count(_ a: [Int]) -> Int { 0 }
        func tally(_ a: [String:Int]) -> Int { 0 }
        func wait(_ a: Double) -> Double { a }
        func greet(_ a: Name) -> Name { a }
        func stack(_ a: [Int]) -> Int { 0 }
        func stack(_ a: [Pet]) -> Int { 0 }
        func pour(_ a: Double) -> Double { a }
        func pour(_ a: Name) -> Name { a }
        struct Mask { struct Set { func union(_ a: Mask.Set) -> Mask.Set { self } } }
        extension Array { func joined(_ a: [Element]) -> [Element] { self } }
        struct Item { let s: String; func shine() -> Item { self } }
        struct Tin { var packed: Int { 0 } }
        struct Depot { struct Shop { static func neat(_ a: Int) -> Int { a } }
            static func sweep(_ a: Int) -> Int { a } }
        struct Barn { struct Shop { static func sweep(_ a: Int) -> Int { a } } }
        struct Yard { struct Shop { static func sweep(_ a: Int) -> Int { a } } }
        extension Vendor.Kit { static func oil(_ a: Int) -> Int { a } }
        #if DEBUG
        func twice(_ a: Int) -> Int { a }
        #else
        func twice(_ a: Int) -> Int { a + a }
        #endif
        """

    private static let callees: ScannedCallees = {
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Sources/Demo/Shop.swift")
        let modules: Set = ["Demo", "utils"]
        let names = ScannedTypeNames(typeDecls: corpus.typeDecls, aliases: corpus.qualifiedAliases, modules: modules)
        return ScannedCallees(corpus.summaries, modules: modules, types: .init(names))
    }()

    /// - Parameter call: a call, and after ` over ` and ` on ` the types that the test gives its first value and
    ///   the one that it is made on.
    private static func candidates(_ call: String) throws -> [FunctionSummary] {
        let receiver = call.components(separatedBy: " on ")
        let operand = receiver[0].components(separatedBy: " over ")
        let expression = try #require(
            Parser.parse(source: operand[0]).statements.first?.item.as(FunctionCallExprSyntax.self)
        )
        let written = WrittenCall(expression)
        return callees.candidates(
            named: try #require(expression.calledExpression.trailingIdentifierName),
            called: callees.withoutModule(written), operandType: operand.dropFirst().first,
            receiverType: receiver.dropFirst().first ?? written.receiverType
        )
    }

    private static func found(_ call: String) throws -> String? {
        let candidates = try candidates(call)
        guard candidates.count == 1, let found = candidates.first else { return nil }
        let owner = found.qualifiedContainingTypeName.map { $0 + "." } ?? ""
        return owner + found.inferenceDisplayName + " " + found.inferenceSignature
    }

    @Test("a call finds the one function that fits it", arguments: [
        ("wash(x)", "wash(_:) (Car) -> Car"),
        ("Shop.wash(x)", "Shop.wash(_:) (Item) -> Item"),
        ("Shop.neat(only: x)", "Shop.neat(only:) (Item) -> Item"),
        ("Shop.neat(x) over Shop.Box", "Shop.neat(_:) (Box) -> Box"),
        ("Depot.Shop.neat(x)", "Depot.Shop.neat(_:) (Int) -> Int"),
        ("x.tidy() over Shop.Item", "Shop.Item.tidy() () -> Item"),
        ("x.fold(y)", "Shop.Item.fold(_:) (Item) -> Item"),
        ("x.meld(y) over Shop.Item on Shop.Item", "Shop.Item.meld(_:) (Self) -> Self"),
        ("Shop().rinse(x)", "Shop.rinse(_:) (Item) -> Item"),
        ("shop.rinse(x) over Shop.Item on Shop", "Shop.rinse(_:) (Item) -> Item"),
        ("twice(x)", "twice(_:) (Int) -> Int"),
        ("x.packed()", "Shop.Item.packed() () -> Int"),
        ("Shop.tag(x)", "Store.tag(_:) (Item) -> Item"),
    ])
    func finds(call: String, expected: String) throws {
        #expect(try Self.found(call) == expected)
    }

    @Test("a type can be spelled in several ways", arguments: [
        ("Demo.Shop.neat(only: x) over Demo.Shop.Item", "Shop.neat(only:) (Item) -> Item"),
        ("Demo.wash(x)", "wash(_:) (Car) -> Car"),
        ("utils.wash(x)", "wash(_:) (Car) -> Car"),
        ("utils.Shop.wash(x)", "Shop.wash(_:) (Item) -> Item"),
        ("Shop.rake(x)", "Store.rake(_:) (Item) -> Item"),
        ("Shop.lid(x) over Crate", "Store.lid(_:) (Crate<Int>) -> Int"),
        ("Shop.hue(x) over Vendor.Token", "Store.hue(_:) (Token) -> Int"),
        ("Shop.glow(x) over Shop.Item", "Store.glow(_:) (some Equatable) -> Int"),
        ("Shop.glint(x) over Shop.Item", "Store.glint(_:) (any Equatable) -> Int"),
        ("x.joined(y) on [Int]", "Array.joined(_:) ([Element]) -> [Element]"),
        ("Store.neat(x) over Store.Item", "Shop.neat(_:) (Item) -> Item"),
        ("shop.polish(x) over Shop.Item", "Shop.polish(_:) (Thing) -> Item"),
        ("Shop.maybe(x) over Shop.Item", "Shop.maybe(_:) (Item?) -> Item?"),
        ("Shop.each(x) over [Shop.Item]", "Shop.each(_:) ([Item]) -> [Item]"),
        ("Shop.same(x) over Int", "Shop.same(_:) (T) -> T"),
        ("Crate<Int>.seal(x)", "Crate.seal(_:) (Int) -> Int"),
        ("Kit.oil(x)", "Vendor.Kit.oil(_:) (Int) -> Int"),
    ])
    func spellings(call: String, expected: String) throws {
        #expect(try Self.found(call) == expected)
    }

    /// The names differ, and the call is right all the same.
    @Test("a value that may fit the parameter doesn't rule the function out", arguments: [
        ("feed(x) over Cat", "feed(_:) (Pet) -> Int"),
        ("count(x) over Array", "count(_:) ([Int]) -> Int"),
        ("tally(x) over [String: Int]", "tally(_:) ([String:Int]) -> Int"),
        ("tally(x) over Dictionary", "tally(_:) ([String:Int]) -> Int"),
        ("wait(x) over TimeInterval", "wait(_:) (Double) -> Double"),
        ("greet(x) over String", "greet(_:) (Name) -> Name"),
        ("wash(x) over MyCar", "wash(_:) (Car) -> Car"),
        ("Shop.rake(x) over Thing", "Store.rake(_:) (Item) -> Item"),
        ("pour(x) over Double", "pour(_:) (Double) -> Double"),
        ("pour(x) over TimeInterval", "pour(_:) (Double) -> Double"),
    ])
    func mayFit(call: String, expected: String) throws {
        #expect(try Self.found(call) == expected)
    }

    @Test("a parameter with a default value can be left out", arguments: [
        ("Shop.paint(x)", "Shop.paint(_:) (Item) -> Item"),
        ("Shop.paint(x, in: 1)", "Shop.paint(_:in:) (Item, Int) -> Item"),
        ("Shop.paint(x, 2)", "Shop.paint(_:_:) (Item, Int) -> Item"),
        ("Shop.paint(x, thickly: true)", "Shop.paint(_:thickly:) (Item, Bool) -> Item"),
    ])
    func defaults(call: String, expected: String) throws {
        #expect(try Self.found(call) == expected)
    }

    @Test("a call that no function fits, or several do, finds none", arguments: [
        "Shop.neat(x) over Car", "x.tidy()", "x.tidy() over Car", "Shop.size(x)", "rinse(x)",
        "Shop.rinse(x)", "shop.neat(only: x)", "self.rinse(x)", ".wash(x)", "wash(x) { 1 }", "wash(car: x)",
        "Shop.paint(x, on: 1)", "Yards.Shop.sweep(x)", "Shop.sweep(x)", "Test.wash(x)",
        // The first may be about a string, and `Kit` in front of the second is no module.
        "x.union(y)", "Kit.Shop.neat(only: x)",
        "Shop.cut(x)", "count(x) over String", "count(x) over Dictionary",
    ])
    func findsNone(call: String) throws {
        #expect(try Self.found(call) == nil)
    }

    /// Only one function has the name, and the test says that it isn't the one.
    @Test("a type that the test states is never passed over", arguments: [
        "x.packed() over Car", "x.fold(y) over Set<Int>", "x.fold(y) on Set<Int>", "wash(x) over Shop.Item",
        "shop.rinse(x) over Shop.Item on Rot", "Rot().rinse(x)",
        // The names end alike, but Swift's own `Set` and the scan's `Shop.Item` are known.
        "x.union(y) on Set<Int>", "x.union(y) on Set", "x.shine() over Shop.Item", "x.shine() on Shop.Item",
    ])
    func statedType(call: String) throws {
        #expect(try Self.found(call) == nil)
    }

    /// `Array` and `Shelf` say too little, or nothing that the scan knows.
    @Test("of several functions that a value may fit, none is chosen", arguments: [
        ("stack(x) over Array", 2), ("stack(x) over [Int]", 1), ("stack(x) over Set<Int>", 0),
        ("pour(x) over Shelf", 2),
        ("twice(x) over Shelf", 1),
    ])
    func several(call: String, count: Int) throws {
        #expect(try Self.candidates(call).count == count)
    }

    @Test("a constructed value says its type", arguments: [
        ("Shop.Item(n: 3)", "Shop.Item"), ("Shop.Item.init(n: 3)", "Shop.Item"), ("Crate<Int>()", "Crate<Int>"),
        ("Shop.make()", nil), ("shop.Item()", nil),
    ] as [(String, String?)])
    func constructed(expression: String, type: String?) throws {
        let call = try #require(Parser.parse(source: expression).statements.first?.item.as(ExprSyntax.self))
        #expect(call.constructedTypeText == type)
    }
}
