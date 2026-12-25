import PropertyLawCore
@testable import SwiftInferCore
import Testing

/// A shape's members are what the kit passes to the synthesized initializer, and that has no
/// parameter for a `let` which already has a value.
@Suite("Constant members — left out of the shape a generator is derived from")
struct ConstantMemberShapeTests {

    private static func strategy(_ body: String) throws -> DerivationStrategy {
        let decls = FunctionScanner.scanCorpus(source: "struct Subject { \(body) }", file: "S.swift").typeDecls
        let shape = try #require(TypeShapeBuilder.shapes(from: decls).first)
        // `verify` derives from the shape stored in the index, `discover` from this one.
        #expect(IndexedTypeShape(from: shape).toKitShape() == shape)
        return DerivationStrategist.strategy(for: shape)
    }

    @Test("the memberwise call leaves the constant out", arguments: [
        "let version: Int = 1; var count: Int",
        // A private one narrows nothing, since the initializer does not take it.
        "private let version: Int = 1; var count: Int",
        "let version: Int = .max; var count: Int",
        "let version: Int = 1, count: Int",
        "var count: Int",
    ])
    func constantsAreNotPassed(body: String) throws {
        guard case let .memberwiseArbitrary(members) = try Self.strategy(body) else {
            Issue.record("no memberwise generator for \(body)")
            return
        }
        #expect(members.map(\.name) == ["count"])
    }

    @Test("a `var` with a default value is still passed")
    func defaultedVariableIsPassed() throws {
        guard case let .memberwiseArbitrary(members) = try Self.strategy("var version: Int = 1; var count: Int") else {
            Issue.record("no memberwise generator")
            return
        }
        #expect(members.map(\.name) == ["version", "count"])
    }

    @Test("a struct of constants alone is built with no arguments")
    func constantsAlone() throws {
        #expect(try Self.strategy("let version: Int = 1") == .initializerBased(arguments: []))
    }
}
