@testable import SwiftInferTestLifter
import SwiftParser
import SwiftSyntax
import Testing

@Suite("A name in a test is read as the test file declares it")
struct SurroundingDeclarationTests {

    private final class Finder: SyntaxVisitor {
        var bindings: [String: ExprSyntax] = [:]

        override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
            bindings[node.pattern.trimmedDescription] = node.initializer?.value
            return .visitChildren
        }
    }

    private static func value(of name: String, in source: String) throws -> ExprSyntax {
        let finder = Finder(viewMode: .sourceAccurate)
        finder.walk(Parser.parse(source: source))
        return try #require(finder.bindings[name])
    }

    private static let suite = """
        typealias Coin = Bank.Coin
        typealias Purse = [Coin]
        typealias Loop = Pool
        typealias Pool = Loop
        typealias Few<T> = Array<T>
        typealias Action = () -> Void
        struct Token {}
        func free(_ a: Int) -> Int { a }
        struct Hand {
            typealias Item = Shop.Item
            struct Slip { init() {} }
            enum Kit { static func trim(_ a: Int) -> Int { a } }
            let stored: (Int) -> Int = { $0 }
            func own(_ a: Int) -> Int { a }
            #if os(macOS)
            func onMac(_ a: Int) -> Int { a }
            typealias Mac = Shop.Mac
            #endif
            struct Inner {
                @Test func law() {
                    typealias Note = Shop.Note
                    struct Local {}
                    func nested(_ a: Int) -> Int { a }
                    let closure = { (a: Int) in a }
                    let it = VALUE
                }
            }
        }
        extension Hand { func added(_ a: Int) -> Int { a }; typealias Late = Shop.Late }
        extension Other { func elsewhere(_ a: Int) -> Int { a }; typealias Away = Shop.Away }
        """

    @Test("an alias means its target, and a type of the suite is named in full", arguments: [
        ("Coin(n: 1)", "Bank.Coin"), ("Purse()", "[Bank.Coin]"), ("Item(n: 1)", "Shop.Item"),
        ("Item.Part(n: 1)", "Shop.Item.Part"), ("Note.init(n: 1)", "Shop.Note"), ("Mac()", "Shop.Mac"),
        ("Late()", "Shop.Late"), ("Slip()", "Hand.Slip"), ("Token()", "Token"), ("Local()", "Local"),
        ("Away()", "Away"), ("Few<Int>()", "Few<Int>"), ("Action()", "Action"), ("Unknown<Item>()", "Unknown<Item>"),
    ])
    func types(expression: String, type: String) throws {
        let value = try Self.value(of: "it", in: Self.suite.replacingOccurrences(of: "VALUE", with: expression))
        #expect(value.constructedTypeText == type)
    }

    @Test("aliases that go round in a circle end")
    func circle() throws {
        let value = try Self.value(of: "it", in: Self.suite.replacingOccurrences(of: "VALUE", with: "Loop()"))
        #expect(["Loop", "Pool"].contains(value.constructedTypeText))
    }

    @Test("only a function that another file can call has nothing in front", arguments: [
        ("free(1)", WrittenCall.Base.nothing), ("unknown(1)", .nothing), ("elsewhere(1)", .nothing),
        ("own(1)", .unclear), ("onMac(1)", .unclear), ("stored(1)", .unclear), ("added(1)", .unclear),
        ("nested(1)", .unclear), ("closure(1)", .unclear),
        ("Kit.trim(1)", .type("Hand.Kit")), ("Item.trim(1)", .type("Shop.Item")), ("item.trim(1)", .value("item")),
    ])
    func calls(expression: String, base: WrittenCall.Base) throws {
        let value = try Self.value(of: "it", in: Self.suite.replacingOccurrences(of: "VALUE", with: expression))
        #expect(WrittenCall(try #require(value.as(FunctionCallExprSyntax.self))).base == base)
    }

    @Test("the types that a test states", arguments: [
        ("let it: Item = make()", "Shop.Item"), ("let it: [String: Item?] = make()", "[String: Shop.Item?]"),
        ("let it: Set<Item> = make()", "Set<Shop.Item>"), ("let it: Purse = make()", "[Bank.Coin]"),
        ("let it: Item.Part = make()", "Shop.Item.Part"),
    ])
    func annotations(binding: String, type: String) {
        let source = """
            typealias Coin = Bank.Coin
            typealias Purse = [Coin]
            final class T: XCTestCase {
                typealias Item = Shop.Item
                func testIt() {
                    \(binding)
                    XCTAssertNotNil(it)
                }
            }
            """
        let slice = SlicerTestHelper.sliceFirstBody(in: source)
        #expect(SetupRegionTypeAnnotationScanner.annotations(in: slice) == ["it": type])
    }

    @Test("the type of a literal", arguments: [
        ("\"a\"", "String"), ("3", "Int"), ("-3", "Int"), ("1.5", "Double"), ("true", "Bool"), ("[1]", "Array"),
        ("[1: 2]", "Dictionary"), ("1...3", "ClosedRange"), ("1..<3", "Range"), ("3 as Int64", "Int64"),
        ("1 + 3", nil), ("make()", nil),
    ] as [(String, String?)])
    func literals(value: String, type: String?) {
        let slice = SlicerTestHelper.sliceFirstBody(in: """
            final class T: XCTestCase { func testIt() {
                let it = \(value)
                XCTAssertNotNil(it)
            } }
            """)
        #expect(SetupRegionTypeAnnotationScanner.literalTypes(in: slice)["it"] == type)
    }
}
