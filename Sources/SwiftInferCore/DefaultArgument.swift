import SwiftSyntax

/// Passing a parameter's default explicitly. `buffer.normalize()` may run an inherited `normalize()`, a
/// closure property or another overload; `buffer.normalize(strict: false)` runs the method that declares
/// `strict: Bool = false`, and does what leaving the default in place would.
enum DefaultArgument {

    /// The argument that passes `parameter`'s default, label included (`strict: false`), or `nil` when it
    /// has none or the default isn't a literal: any other expression is read in the declaration's scope,
    /// and `Date()` is a different value each time.
    ///
    /// A literal that would read as another type outside the declaration says which it is
    /// (`by: 1 as CGFloat`), so an overload over that other type isn't called instead.
    static func text(for parameter: FunctionParameterSyntax) -> String? {
        let type = parameter.type.trimmedDescription
        // Nothing would fix the generic type behind `some`.
        guard let value = parameter.defaultValue?.value, !type.split(whereSeparator: { !$0.isLetter }).contains("some"),
              let literal = literal(value, for: type) else { return nil }
        return parameter.firstName.text == "_" ? literal : "\(parameter.firstName.text): \(literal)"
    }

    private static func literal(_ value: ExprSyntax, for type: String) -> String? {
        let text = value.trimmedDescription
        let natural: Bool
        switch value.as(ExprSyntaxEnum.self) {
        case .nilLiteralExpr:
            return text

        case .booleanLiteralExpr:
            natural = type == "Bool"

        case .integerLiteralExpr:
            natural = type == "Int"

        case .floatLiteralExpr:
            natural = type == "Double"

        case .prefixOperatorExpr(let negated) where negated.operator.text == "-":
            return literal(negated.expression, for: type).map { "-\($0)" }

        case .stringLiteralExpr(let string):
            guard string.representedLiteralValue != nil, !text.contains("\n") else { return nil }
            natural = type == "String"

        case .arrayExpr(let array) where array.elements.isEmpty:
            natural = type.hasPrefix("[") && type.hasSuffix("]")

        case .dictionaryExpr where text == "[:]":
            natural = type.hasPrefix("[") && type.hasSuffix("]")

        default:
            return nil
        }
        return natural ? text : "\(text) as \(type)"
    }
}
