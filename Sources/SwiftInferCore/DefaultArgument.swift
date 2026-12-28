import SwiftSyntax

/// A parameter's literal default, written out so that a generated call can pass it.
///
/// Leaving a default in place is not safe: `buffer.normalize()` may run an inherited `normalize()`, a
/// closure property or another overload. So the call names the function in full and passes the value
/// (`buffer.normalize(strict:)(false)`). A property never has argument labels, and the value's type
/// settles which overload is meant.
public struct DefaultArgument: Codable, Equatable, Sendable {

    /// The argument label, or `_`.
    public let label: String

    /// The default as declared (`1`), for a reader.
    public let literal: String

    /// The default as passed. It says its type where the literal alone would read as another one
    /// (`1 as CGFloat`, `nil as Any?`).
    public let value: String

    /// `strict: false`, or `false` for an unlabelled parameter.
    public var text: String { label == "_" ? literal : "\(label): \(literal)" }

    init(label: String, literal: String, value: String) {
        self.label = label
        self.literal = literal
        self.value = value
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
        label = parameter.firstName.text
        literal = expression.trimmedDescription
        value = declared.description == type
            ? literal : "\(literal) as \(TypeQualifier(for: parameter).rewrite(declared).description)"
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

    /// The call `callee(first:second:)(…)`, which runs the function with exactly these labels.
    /// `labels` and `values` are for the parameters before the defaulted ones.
    public static func call(_ callee: String, passing: [Self], labels: [String] = [], values: [String] = []) -> String {
        let name = (labels + passing.map(\.label)).map { "\($0):" }.joined()
        guard !name.isEmpty else { return "\(callee)()" }
        return "\(callee)(\(name))(\((values + passing.map(\.value)).joined(separator: ", ")))"
    }
}
