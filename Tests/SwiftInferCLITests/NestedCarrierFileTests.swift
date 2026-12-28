@testable import SwiftInferCLI
import Testing

/// What accept writes beside the idempotence tests of `NestedCarrierGateTests`, for a type inside another one.
@Suite("Accept writes files over nested types that can compile")
struct NestedCarrierFileTests {

    /// The law compares two copies of the receiver, so `==` is asked of the type the method is in.
    @Test("a mutating and a non-mutating form are compared only if their type has `==`", arguments: [
        ("struct Style", "Self", false), ("struct Style: Equatable", "Self", true),
        ("struct Style: AdditiveArithmetic", "Style", true),
        ("enum Outer { struct Style", "Style", false), ("enum Outer { struct Style: Hashable", "Style", true),
    ])
    func dualStyle(declaration: String, operand: String, isWritten: Bool) throws {
        let accepted = try AcceptedFiles.accept("""
            \(declaration) { var size: Int
                mutating func merge(_ other: \(operand)) { size += other.size }
                func merging(_ other: \(operand)) -> \(operand) { var copy = self; copy.merge(other); return copy }
            }\(declaration.hasPrefix("enum") ? " }" : "")
            """)
        #expect(accepted.files.contains { $0.contains("DualStyle") } == isWritten, "\(accepted)")
    }

    /// `Kind` is `Outer.Kind`, and the generator for `Coin` builds a `Money`.
    @Test("a file imports the modules its nested type needs, and no namesake's", arguments: [
        ("struct Palette { enum Kind { case dark } }", false), ("public struct Money { let cents: Int }", true),
    ])
    func imports(other: String, isNeeded: Bool) throws {
        let accepted = try AcceptedFiles.accept("""
            import Other
            public struct Outer { typealias Coin = Money; enum Kind { case wall }
                public struct Item: Equatable { let kind: Kind; let price: Coin } }
            public func normalize(_ item: Outer.Item) -> Outer.Item { item }
            """, other: ("Other", other))
        #expect(accepted.files == ["NormalizeIdempotenceTests.swift"], "\(accepted)")
        #expect(accepted.text.contains("@testable import Other") == isNeeded, "\(accepted)")
    }

    /// Nothing outside the accessor can name `Box`, and `Outer.Box` is no better.
    @Test("a generic type inside an accessor still counts as generic")
    func genericTypeInAccessor() throws {
        let accepted = try AcceptedFiles.accept("""
            public struct Outer { public static var live: Int {
                struct Box<T> { let value: T; static func normalize(_ count: Int) -> Int { count } }
                return Box<Int>.normalize(1) } }
            """)
        #expect(accepted.files.isEmpty, "\(accepted)")
    }
}
