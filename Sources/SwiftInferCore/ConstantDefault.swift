import SwiftSyntax

/// What a stored `let` with a default value holds: `let version: Int = 1`.
///
/// Swift leaves such a property out of the synthesized initializer, and no other initializer may
/// assign it, so `TypeShapeBuilder` leaves it out of a shape's members. A printed value still shows
/// it. For that reader this travels beside the kit's shape, as `sourceFileByTypeName` does, and
/// lands on the index's mirror of it.
public enum ConstantDefault: String, Codable, Sendable, Equatable {
    /// Written as a literal, so every value of the type holds the same one.
    case literal
    /// Anything else. `let id: UUID = UUID()` holds a new value each time.
    case computed

    init(_ initializer: ExprSyntax) {
        self = Self.isLiteral(initializer) ? .literal : .computed
    }

    /// The constants each type declares, by `TypeDecl.qualifiedName`, which is `TypeShape.name`.
    /// The first declaration wins, as in `TypeShapeBuilder`. A type with none is absent.
    public static func byType(_ typeDecls: [TypeDecl]) -> [String: [String: Self]] {
        var seen: Set<String> = []
        var index: [String: [String: Self]] = [:]
        for decl in typeDecls where decl.kind != .extension && seen.insert(decl.qualifiedName).inserted {
            if !decl.constantDefaults.isEmpty { index[decl.qualifiedName] = decl.constantDefaults }
        }
        return index
    }

    private static func isLiteral(_ expression: ExprSyntax) -> Bool {
        switch expression.as(ExprSyntaxEnum.self) {
        case .integerLiteralExpr, .floatLiteralExpr, .booleanLiteralExpr, .nilLiteralExpr:
            return true

        case let .stringLiteralExpr(string):
            return string.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }

        case let .prefixOperatorExpr(prefixed):
            return prefixed.operator.text == "-" && isLiteral(prefixed.expression)

        case let .arrayExpr(array):
            return array.elements.allSatisfy { isLiteral($0.expression) }

        case let .dictionaryExpr(dictionary):
            guard case let .elements(elements) = dictionary.content else { return true }
            return elements.allSatisfy { isLiteral($0.key) && isLiteral($0.value) }

        default:
            return false
        }
    }
}
