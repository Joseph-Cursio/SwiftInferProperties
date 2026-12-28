import SwiftSyntax

/// A parameter's literal default, written out so that a generated call can pass it.
///
/// Leaving a default in place is not safe: `buffer.normalize()` may run an inherited `normalize()`, a
/// closure property or another overload. `buffer.normalize(strict: false)` is resolved by its label and by
/// the type of its value. The full name, `buffer.normalize(strict:)(false)`, is not a safer form: Swift
/// then prefers the more general overload (`strict: Bool?`).
public struct DefaultArgument: Codable, Equatable, Sendable {

    /// The argument label, or `_`.
    public let label: String

    /// The default as declared (`1`).
    public let literal: String

    /// The default with its declared type, where the literal alone would read as another one or as none
    /// (`1 as CGFloat`, `nil as Any?`), so an overload over that other type isn't called instead.
    public let typed: String

    /// Whether the declared type is one the standard library or an enclosing type declares, so a caller
    /// can name it. `Logger` may need an import the caller doesn't have.
    public let isTypeNameable: Bool

    /// `strict: false`, or `false` for an unlabelled parameter.
    public var text: String { labelled(literal) }

    /// The argument with its type, for a caller that can do without the call when it doesn't compile.
    public var typedText: String { labelled(typed) }

    /// The argument with its type if the caller is sure to be able to name it.
    public var nameableText: String { labelled(isTypeNameable ? typed : literal) }

    init(label: String, literal: String, typed: String? = nil, isTypeNameable: Bool = true) {
        self.label = label
        self.literal = literal
        self.typed = typed ?? literal
        self.isTypeNameable = isTypeNameable
    }

    /// `parameter`'s default, or `nil` when it has none or the default isn't a literal: any other
    /// expression is read in the declaration's scope, and `Date()` is a different value each time.
    init?(_ parameter: FunctionParameterSyntax) {
        // Nothing would fix the generic type behind `some`, and `as` takes no `sending` or `@autoclosure`.
        guard let expression = parameter.defaultValue?.value, !parameter.type.is(AttributedTypeSyntax.self),
              !parameter.type.tokens(viewMode: .sourceAccurate).contains(where: { $0.tokenKind == .keyword(.some) }),
              let type = Self.typeOfPlainLiteral(expression) else { return nil }
        var declared = parameter.type.trimmed
        if let optional = declared.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            declared = TypeSyntax(OptionalTypeSyntax(wrappedType: optional.wrappedType))
        }
        let qualifier = TypeQualifier(for: parameter)
        let qualified = qualifier.rewrite(declared).description
        let written = expression.trimmedDescription
        self.init(
            label: parameter.firstName.text,
            literal: written,
            typed: qualified == type ? written : "\(written) as \(qualified)",
            isTypeNameable: !qualifier.sawUnknownName
        )
    }

    /// The type `expression` has with nothing else to go by, `""` when it has none, or `nil` when it isn't
    /// a plain literal.
    private static func typeOfPlainLiteral(_ expression: ExprSyntax) -> String? {
        switch expression.as(ExprSyntaxEnum.self) {
        case .nilLiteralExpr:
            return ""

        case .booleanLiteralExpr:
            return "Bool"

        case .integerLiteralExpr:
            return "Int"

        case .floatLiteralExpr:
            return "Double"

        case .prefixOperatorExpr(let negated) where negated.operator.text == "-":
            let type = typeOfPlainLiteral(negated.expression)
            return type == "Int" || type == "Double" ? type : nil

        case .stringLiteralExpr(let string):
            return string.representedLiteralValue == nil || string.trimmedDescription.contains("\n") ? nil : "String"

        case .arrayExpr(let array):
            return array.elements.isEmpty ? "" : nil

        case .dictionaryExpr(let dictionary):
            return dictionary.content.is(TokenSyntax.self) ? "" : nil

        default:
            return nil
        }
    }

    private func labelled(_ value: String) -> String { Self.argument(value, label: label) }

    /// `value` as the argument of a parameter labelled `label`.
    public static func argument(_ value: String, label: String) -> String {
        label == "_" ? value : "\(label): \(value)"
    }
}
