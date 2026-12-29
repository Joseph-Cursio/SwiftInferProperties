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
    /// (`1 as CGFloat`, `nil as Any?`), so an overload over that other type isn't called instead. The caller
    /// may lack an import the type needs. Then the call doesn't compile, where without the type it could
    /// run another function.
    public let typed: String

    /// The argument as a report shows it: `strict: false`, or `false` for an unlabelled parameter.
    public var text: String { labelled(literal) }

    /// The argument as a generated call passes it.
    public var typedText: String { labelled(typed) }

    init(label: String, literal: String, typed: String? = nil) {
        self.label = label
        self.literal = literal
        self.typed = typed ?? literal
    }

    /// Whether `parameter` has a default that can be written in a call. Only a literal can: any other
    /// expression is read in the declaration's scope, and `Date()` is a different value each time.
    static func canWrite(_ parameter: FunctionParameterSyntax) -> Bool {
        // Nothing would fix the generic type behind `some`, and `as` takes no `sending` or `@autoclosure`.
        parameter.defaultValue.flatMap { typeOfPlainLiteral($0.value) } != nil
            && !parameter.type.is(AttributedTypeSyntax.self)
            && !parameter.type.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .keyword(.some) }
    }

    /// `parameter`'s default, or `nil` when it has none that `canWrite` accepts.
    init?(_ parameter: FunctionParameterSyntax, in declarations: EnclosingTypes) {
        guard Self.canWrite(parameter), let expression = parameter.defaultValue?.value else { return nil }
        var declared = parameter.type.trimmed
        if let optional = declared.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            declared = TypeSyntax(OptionalTypeSyntax(wrappedType: optional.wrappedType))
        }
        let qualified = TypeQualifier(for: parameter, in: declarations).rewrite(declared).description
        let written = expression.trimmedDescription
        self.init(
            label: parameter.firstName.text,
            literal: written,
            typed: qualified == Self.typeOfPlainLiteral(expression) ? written : "\(written) as \(qualified)"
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
