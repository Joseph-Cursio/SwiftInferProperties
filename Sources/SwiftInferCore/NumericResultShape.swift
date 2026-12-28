import SwiftSyntax

/// Where the floating-point numbers sit in a result type, read from its spelling (#764).
///
/// NaN is not equal to itself, so `f(x) == f(x)` fails a pure function that returns
/// one. `FloatingPointEquatableTypes` answers for a result that IS a number. This answers for one
/// that holds numbers — `[Double]`, `(low: Double, high: Double)`, `[String: Float]?` — so that the
/// two results can be compared part by part, and only the numbers are allowed to be NaN.
///
/// ⚠ **The spelling is the limit**, as it is for `TupleResultShape`. A struct that stores a
/// `Double`, a typealias (`TimeInterval` too: a project may declare a type of that name), a `Set`
/// and a dictionary's keys all read as `plain`, and compare with `==` as before. The other way
/// round, a project's own type named `Float16` reads as the standard one, as it does for
/// `FloatingPointEquatableTypes`, and a stub over `[Float16]` then does not compile.
///
/// **Not decided by asking whether the result equals itself**, which looks more general: `Array`'s
/// `==` returns `true` at once for two arrays that share storage, so `[.nan]` equals itself.
public indirect enum NumericResultShape: Equatable, Sendable {

    /// A type that conforms to `FloatingPoint`.
    case number

    /// Any other type, compared with `==`.
    case plain

    /// An `Array`, `ArraySlice` or `ContiguousArray`.
    case elements(Self)

    /// A `Dictionary`, by its values.
    case values(Self)

    case optional(Self)

    case tuple([Self])

    /// The shape of the type spelled `typeText`, or `nil` when no number shows in it.
    public init?(typeText: String) {
        guard let type = TupleResultShape.parsedType(typeText) else { return nil }
        let shape = Self.shape(of: type)
        guard shape != .plain else { return nil }
        self = shape
    }

    /// The shape of `try?` on a call that returns this: `try?` adds no second `Optional`.
    public var asOptional: Self {
        if case .optional = self { return self }
        return .optional(self)
    }

    private static func shape(of type: TypeSyntax) -> Self {
        if let attributed = type.as(AttributedTypeSyntax.self) { return shape(of: attributed.baseType) }
        if let optional = type.as(OptionalTypeSyntax.self) { return wrapping(optional.wrappedType) { .optional($0) } }
        if let array = type.as(ArrayTypeSyntax.self) { return wrapping(array.element) { .elements($0) } }
        if let dictionary = type.as(DictionaryTypeSyntax.self) { return wrapping(dictionary.value) { .values($0) } }
        if let tuple = type.as(TupleTypeSyntax.self) {
            let parts = tuple.elements.map { shape(of: $0.type) }
            if parts.count == 1 { return parts[0] }
            return parts.contains { $0 != .plain } ? .tuple(parts) : .plain
        }
        return namedShape(of: type)
    }

    private static func namedShape(of type: TypeSyntax) -> Self {
        let name: String
        let clause: GenericArgumentClauseSyntax?
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            (name, clause) = (identifier.name.text, identifier.genericArgumentClause)
        } else if let member = type.as(MemberTypeSyntax.self),
                  member.baseType.as(IdentifierTypeSyntax.self)?.name.text == "Swift" {
            (name, clause) = (member.name.text, member.genericArgumentClause)
        } else {
            return .plain
        }
        let arguments = clause?.arguments.compactMap { generic -> TypeSyntax? in
            guard case .type(let argument) = generic.argument else { return nil }
            return argument
        } ?? []
        switch (name, arguments.count) {
        case ("Double", 0), ("Float", 0), ("Float16", 0), ("Float80", 0), ("CGFloat", 0):
            return .number

        case ("Optional", 1):
            return wrapping(arguments[0]) { .optional($0) }

        case ("Array", 1), ("ArraySlice", 1), ("ContiguousArray", 1):
            return wrapping(arguments[0]) { .elements($0) }

        case ("Dictionary", 2):
            return wrapping(arguments[1]) { .values($0) }

        default:
            return .plain
        }
    }

    private static func wrapping(_ inner: TypeSyntax, _ wrap: (Self) -> Self) -> Self {
        let shape = shape(of: inner)
        return shape == .plain ? .plain : wrap(shape)
    }
}
