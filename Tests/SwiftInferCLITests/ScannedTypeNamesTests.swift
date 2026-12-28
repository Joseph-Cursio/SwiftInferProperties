@testable import SwiftInferCLI
@testable import SwiftInferCore
import SwiftInferTemplates
import Testing

/// How a name in a signature is spelled for a test file. Each expected spelling was checked with `swiftc`:
/// it names the type that the function takes.
@Suite("A signature's names are read in the scope they are written in")
struct ScannedTypeNamesTests {

    /// The first parameter's type of the function `subject` in `source`, as a test names it.
    private static func spelled(_ source: String) throws -> String {
        let corpus = FunctionScanner.scanCorpus(source: source, file: "F.swift")
        let names = ScannedTypeNames(typeDecls: corpus.typeDecls, aliases: corpus.qualifiedAliases)
        let subject = try #require(corpus.summaries.first { $0.name == "subject" })
        return names.spelled(subject.parameters[0].typeText, in: ScannedTypeNames.Scope(of: subject.inferenceEvidence))
    }

    @Test("a nested name is found from the innermost scope outward", arguments: [
        ("enum A { struct B {}; static func subject(_: B) {} }", "A.B"),
        ("enum A { struct B {}; struct C { static func subject(_: [B]?) {} } }", "[A.B]?"),
        ("struct B {}; enum A { struct B {}; static func subject(_: B) {} }", "A.B"),
        ("struct B {}; enum A { static func subject(_: B) {} }", "B"),
        ("enum A { enum M { struct L {} }; static func subject(_: M.L) {} }", "A.M.L"),
        ("enum A { struct B {}; static func subject(_: [String: (B, Int)]) {} }", "[String: (A.B, Int)]"),
        ("enum A { struct B {}; static func subject(_: (B: Int, C: B)) {} }", "(B: Int, C: A.B)"),
        ("enum A { struct B {} }; extension A { static func subject(_: B) {} }", "A.B"),
        ("struct A { func subject(_: Self) {} }", "A"),
        ("enum A { struct B { func subject(_: [Self]) {} } }", "[A.B]"),
        ("struct Node { struct Node { func subject(_: Self) {} } }", "Node.Node"),
        ("struct Node { struct Node {}; func subject(_: Self) {} }", "Node"),
    ])
    func lookup(source: String, expected: String) throws {
        #expect(try Self.spelled(source) == expected)
    }

    /// `extension A.B` sees the members of `A.B`, and neither `A`'s nor `B` itself.
    @Test("an extension of a nested type does not see the outer type's members", arguments: [
        ("struct I {}; enum A { struct I {}; struct B {} }; extension A.B { func subject(_: I) {} }", "I"),
        ("struct B {}; enum A { struct B {} }; extension A.B { func subject(_: B) {} }", "B"),
        ("enum A { struct B { struct C {} } }; extension A.B { func subject(_: C) {} }", "A.B.C"),
        ("enum A { struct B {} }; extension A.B { func subject(_: Self) {} }", "A.B"),
    ])
    func extensionScope(source: String, expected: String) throws {
        #expect(try Self.spelled(source) == expected)
    }

    @Test("a nearer alias or type parameter hides an outer type", arguments: [
        ("enum A { struct I {}; struct B { typealias I = Int; func subject(_: I) {} } }", "Int"),
        ("enum A { struct C {}; struct B { typealias I = C; func subject(_: I) {} } }", "A.C"),
        ("enum A { struct C { struct D {} }; typealias I = C; static func subject(_: I.D) {} }", "A.C.D"),
        ("enum A { typealias F = (Int) -> Int; static func subject(_: F?) {} }", "A.F?"),
        ("enum A { typealias P = (Int,Int); static func subject(_: P) {} }", "A.P"),
        ("enum A { struct T {}; static func subject<T>(_: T) {} }", "T"),
        ("enum A { struct T {}; struct B<T> { func subject(_: T) {} } }", "T"),
    ])
    func hidden(source: String, expected: String) throws {
        #expect(try Self.spelled(source) == expected)
    }

    /// Not valid Swift, but a scan may read it.
    @Test("an alias that leads back to itself comes to an end")
    func circularAlias() throws {
        #expect(try Self.spelled("enum A { typealias I = J; typealias J = I; static func subject(_: I) {} }") == "I")
    }

    @Test("names that need no scope are left alone", arguments: [
        "Int", "some Collection<Int>", "@Sendable (Int) -> String", "(any Error)?", "A.B", "Foundation.URL",
    ])
    func unchanged(typeText: String) throws {
        #expect(try Self.spelled("enum A { struct B {} }; func subject(_: \(typeText)) {}") == typeText)
    }
}
