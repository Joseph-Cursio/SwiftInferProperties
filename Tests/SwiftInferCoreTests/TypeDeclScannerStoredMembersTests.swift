import PropertyLawCore
@testable import SwiftInferCore
import Testing

@Suite("FunctionScanner.scanCorpus — stored members + init/gen detection (M4.1)")
struct TypeDeclScannerStoredMembersTests {

    @Test
    func capturesStoredMembersInSourceOrder() throws {
        let source = """
        struct Point {
            let x: Int
            let y: Int
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Test.swift")
        let decl = try #require(corpus.typeDecls.first)
        #expect(decl.storedMembers.map(\.name) == ["x", "y"])
        #expect(decl.storedMembers.map(\.typeName) == ["Int", "Int"])
        #expect(decl.hasUserInit == false)
        #expect(decl.hasUserGen == false)
    }

    @Test
    func capturesMultiBindingStoredPropertiesAsSeparateMembers() throws {
        let source = """
        struct Pair {
            let lhs: Int, rhs: String
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Test.swift")
        let decl = try #require(corpus.typeDecls.first)
        #expect(decl.storedMembers == [
            StoredMember(name: "lhs", typeName: "Int"),
            StoredMember(name: "rhs", typeName: "String"),
        ])
    }

    @Test
    func skipsComputedAndStaticPropertiesFromStoredMembers() throws {
        // Computed properties carry an accessor block; static properties
        // are filtered before binding inspection. Both must be excluded
        // from the strategist's stored-property list.
        let source = """
        struct Bag {
            let raw: Int
            static let empty: Bag = Bag(raw: 0)
            var doubled: Int { raw * 2 }
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Test.swift")
        let decl = try #require(corpus.typeDecls.first)
        #expect(decl.storedMembers.map(\.name) == ["raw"])
    }

    @Test
    func capturesHasUserInitOnStructWithExplicitInit() throws {
        let source = """
        struct Wallet {
            let balance: Int
            init(balance: Int) {
                self.balance = balance
            }
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Test.swift")
        let decl = try #require(corpus.typeDecls.first)
        #expect(decl.hasUserInit == true)
        // hasUserInit doesn't affect storedMembers — the strategist
        // gates membersise derivation on the conjunction at decision time.
        #expect(decl.storedMembers.map(\.name) == ["balance"])
    }

    @Test
    func extensionWithInitDoesNotSetHasUserInitOnTheExtensionRecord() throws {
        // Inits in extensions don't suppress the synthesised memberwise
        // init per the strategist contract — the extension's TypeDecl
        // must report hasUserInit = false even when its body has an init.
        let source = """
        struct Foo {
            let n: Int
        }
        extension Foo {
            init(double n: Int) {
                self.init(n: n * 2)
            }
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Test.swift")
        let primary = try #require(corpus.typeDecls.first { $0.kind == .struct })
        let extn = try #require(corpus.typeDecls.first { $0.kind == .extension })
        #expect(primary.hasUserInit == false)
        #expect(extn.hasUserInit == false)
        // Extensions never carry stored members either — Swift won't
        // even compile a stored property in an extension.
        #expect(extn.storedMembers.isEmpty)
    }

    @Test
    func capturesHasUserGenOnStaticGenMethod() throws {
        let source = """
        struct Widget {
            let id: Int
            static func gen() -> Gen<Widget> {
                Gen.always(Widget(id: 0))
            }
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Test.swift")
        let decl = try #require(corpus.typeDecls.first)
        #expect(decl.hasUserGen == true)
    }

    @Test
    func instanceLevelGenMethodDoesNotSetHasUserGen() throws {
        // A non-static `func gen()` is an instance method, not a
        // factory — strategist Strategy A only honours `static` so the
        // scanner's flag must too.
        let source = """
        struct Widget {
            let id: Int
            func gen() -> Int { id }
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Test.swift")
        let decl = try #require(corpus.typeDecls.first)
        #expect(decl.hasUserGen == false)
    }

    @Test
    func extensionWithStaticGenMethodSetsHasUserGenOnExtensionRecord() throws {
        let source = """
        struct Widget {
            let id: Int
        }
        extension Widget {
            static func gen() -> Gen<Widget> { Gen.always(Widget(id: 0)) }
        }
        """
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Test.swift")
        let primary = try #require(corpus.typeDecls.first { $0.kind == .struct })
        let extn = try #require(corpus.typeDecls.first { $0.kind == .extension })
        #expect(primary.hasUserGen == false)
        #expect(extn.hasUserGen == true)
    }

    // MARK: - Properties that share one written type (#795)

    private func storedMembers(_ body: String, kind: String = "struct") throws -> [String] {
        let corpus = FunctionScanner.scanCorpus(source: "\(kind) S {\n\(body)\n}", file: "Test.swift")
        return try #require(corpus.typeDecls.first).storedMembers.map { "\($0.name): \($0.typeName)" }
    }

    /// The syntax tree puts the annotation on the last binding only. The expectations are what the
    /// memberwise initializer takes, compiled and run on Swift 6.4.1 (2026-12-26), but for two rows:
    /// - A struct holding the `title` line needs an `init` of its own. Without one, Swift says
    ///   "return from initializer without initializing all stored properties".
    /// - `Pair` is a typealias, so its parts are lost, though the initializer does take them.
    @Test(arguments: [
        ("let x, y: Int", ["x: Int", "y: Int"]),
        // Three names: `x` is two bindings away from the type.
        ("let x, y, z: Double", ["x: Double", "y: Double", "z: Double"]),
        ("var x, y: Int?", ["x: Int?", "y: Int?"]),
        ("let a: Int, b, c: String", ["a: Int", "b: String", "c: String"]),
        // `title` is a `String`, from its value. Lending it `Int` would be a wrong type.
        ("var title = \"\", count: Int", ["count: Int"]),
        ("let (top, side): (Int, String)", ["top: Int", "side: String"]),
        ("let (a, (b, c)): (Int, (Int, String))", ["a: Int", "b: Int", "c: String"]),
        ("let (a, b): (p: Int, q: String)", ["a: Int", "b: String"]),
        ("let (a, _): (Int, String)", ["a: Int"]),
        ("var (a, b): (Int, Int) = (1, 2)", ["a: Int", "b: Int"]),
        ("let (a, b): Pair", []),
    ])
    func readsEveryNameThatSharesAWrittenType(body: String, expected: [String]) throws {
        #expect(try storedMembers(body) == expected)
    }

    @Test
    func sharedTypeCarriesTheAccessLevelToEveryName() throws {
        let corpus = FunctionScanner.scanCorpus(source: "struct S { private let x, y: Int }", file: "Test.swift")
        let decl = try #require(corpus.typeDecls.first)
        #expect(decl.storedMembers == [
            StoredMember(name: "x", typeName: "Int", accessLevel: .private),
            StoredMember(name: "y", typeName: "Int", accessLevel: .private),
        ])
    }

    /// The kit's own reader leaves this `id` out, and with it the type would stop counting as one
    /// that has an identity.
    @Test
    func aLetWithAValueIsStillAMember() throws {
        #expect(try storedMembers("let id: UUID = UUID()") == ["id: UUID"])
    }

    /// No initializer takes a `let` that already has a value. Swift allows the tuple form in a
    /// class or an actor, so reading its names must not put them in the shape.
    @Test
    func aTupleLetWithAValueStaysOutOfTheShape() throws {
        let source = """
        final class Grid {
            let (rows, columns): (Int, Int) = (1, 2)
            let (first, second) = ("a", "b")
            let depth: Int
            init(depth: Int) { self.depth = depth }
        }
        """
        let decls = FunctionScanner.scanCorpus(source: source, file: "Test.swift").typeDecls
        let decl = try #require(decls.first)
        #expect(Set(decl.constantDefaults.keys) == ["rows", "columns", "first", "second"])
        let shape = try #require(TypeShapeBuilder.shapes(from: decls).first)
        #expect(shape.storedMembers.map(\.name) == ["depth"])
    }
}
