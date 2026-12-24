import SwiftInferCore
import SwiftParser
import SwiftSyntax

/// Turns a value a verify stub printed with `String(reflecting:)` into a Swift expression that
/// builds it, or `nil` when it cannot be shown to.
///
/// **Why the printed text is not used as it stands.** Swift prints a struct as
/// `Module.Bag(items: [1])`, which often reads as a call to its initializer and often is not one:
/// the type may declare a different initializer, hold a `private` member, print through its own
/// `description`, or contain a `Date`, whose text is not an expression. A test written from such
/// text does not compile. So the text is read against the type's declared members, and anything not
/// recognised declines.
///
/// A struct's own initializer counts when it takes exactly the stored members, by name and type.
/// What its body does with them is not read: one that stores something else builds another value.
struct CounterexampleSource {

    /// The package's types, keyed by qualified name (`Bag`, `Bag.Mark`).
    let shapes: [String: IndexedTypeShape]

    /// `text` as an expression of `typeName`.
    func expression(for text: String, ofType typeName: String) -> String? {
        guard let value = Self.initializer("let value = \(text)")?.value,
              let type = Self.initializer("let value: \(typeName) = 0")?.type else { return nil }
        return write(value, as: type)
    }

    /// The single binding of `declaration`, when it parses as one statement with no error.
    private static func initializer(_ declaration: String) -> (type: TypeSyntax?, value: ExprSyntax)? {
        let tree = Parser.parse(source: declaration)
        guard !tree.hasError, tree.statements.count == 1,
              let variable = tree.statements.first?.item.as(VariableDeclSyntax.self),
              variable.bindings.count == 1, let binding = variable.bindings.first,
              let value = binding.initializer?.value else { return nil }
        return (binding.typeAnnotation?.type, value)
    }

    private func write(_ value: ExprSyntax, as type: TypeSyntax) -> String? {
        if let optional = type.as(OptionalTypeSyntax.self) {
            return writeOptional(value, wrapped: optional.wrappedType)
        }
        if let array = type.as(ArrayTypeSyntax.self) {
            return writeArray(value, element: array.element)
        }
        if let dictionary = type.as(DictionaryTypeSyntax.self) {
            return writeDictionary(value, key: dictionary.key, value: dictionary.value)
        }
        if let tuple = type.as(TupleTypeSyntax.self) { return writeTuple(value, types: tuple.elements.map(\.type)) }
        if let identifier = type.as(IdentifierTypeSyntax.self), let clause = identifier.genericArgumentClause {
            let arguments = clause.arguments.compactMap { $0.argument.as(TypeSyntax.self) }
            return writeGeneric(value, name: identifier.name.text, arguments: arguments)
        }
        let name = type.trimmedDescription
        return writeScalar(value, typeName: name.hasPrefix("Swift.") ? String(name.dropFirst(6)) : name)
            ?? writeNominal(value)
    }

    private func writeGeneric(_ value: ExprSyntax, name: String, arguments: [TypeSyntax]) -> String? {
        guard let first = arguments.first, let last = arguments.last else { return nil }
        switch (name, arguments.count) {
        case ("Optional", 1): return writeOptional(value, wrapped: first)

        case ("Set", 1): return writeSet(value, element: first)

        case ("Array", 1), ("OrderedSet", 1), ("Deque", 1): return writeArray(value, element: first)

        case ("Dictionary", 2), ("OrderedDictionary", 2): return writeDictionary(value, key: first, value: last)

        // swift-numerics prints one as `(1.0, 2.0)`, and as `inf` when it is not finite.
        case ("Complex", 1): return writeTuple(value, types: [first, first]).map { "Complex\($0)" }

        default: return nil
        }
    }

    // MARK: - Standard library values

    private func writeScalar(_ value: ExprSyntax, typeName: String) -> String? {
        let text = value.trimmedDescription
        switch typeName {
        case "Bool":
            return value.is(BooleanLiteralExprSyntax.self) ? text : nil

        case "String", "Character":
            guard let literal = value.as(StringLiteralExprSyntax.self),
                  literal.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }) else { return nil }
            return text

        case "Double", "Float":
            // `nan` and `inf` print as bare names, so they decline here.
            return Self.magnitude(value).is(FloatLiteralExprSyntax.self) || Self.isInteger(value) ? text : nil

        default:
            return FixedWidthIntegerNames.names.contains(typeName) && Self.isInteger(value) ? text : nil
        }
    }

    private static func magnitude(_ value: ExprSyntax) -> ExprSyntax {
        guard let prefix = value.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-" else { return value }
        return prefix.expression
    }

    private static func isInteger(_ value: ExprSyntax) -> Bool {
        magnitude(value).is(IntegerLiteralExprSyntax.self)
    }

    private func writeOptional(_ value: ExprSyntax, wrapped: TypeSyntax) -> String? {
        if value.is(NilLiteralExprSyntax.self) { return "nil" }
        // `.some`, because `Optional(nil)` as a `T??` is the outer `nil`.
        return onlyArgument(of: "Optional", in: value).flatMap { write($0, as: wrapped) }.map { ".some(\($0))" }
    }

    private func writeSet(_ value: ExprSyntax, element: TypeSyntax) -> String? {
        onlyArgument(of: "Set", in: value).flatMap { writeArray($0, element: element) }.map { "Set(\($0))" }
    }

    /// `x` in `callee(x)`.
    private func onlyArgument(of callee: String, in value: ExprSyntax) -> ExprSyntax? {
        guard let call = value.as(FunctionCallExprSyntax.self),
              call.calledExpression.trimmedDescription == callee,
              call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil else { return nil }
        return argument.expression
    }

    private func writeTuple(_ value: ExprSyntax, types: [TypeSyntax]) -> String? {
        guard let tuple = value.as(TupleExprSyntax.self), tuple.elements.count == types.count else { return nil }
        let written = zip(tuple.elements, types).compactMap { write($0.expression, as: $1) }
        return written.count == types.count ? "(\(written.joined(separator: ", ")))" : nil
    }

    private func writeArray(_ value: ExprSyntax, element: TypeSyntax) -> String? {
        guard let array = value.as(ArrayExprSyntax.self) else { return nil }
        let elements = array.elements.compactMap { write($0.expression, as: element) }
        guard elements.count == array.elements.count else { return nil }
        return "[\(elements.joined(separator: ", "))]"
    }

    private func writeDictionary(_ value: ExprSyntax, key: TypeSyntax, value valueType: TypeSyntax) -> String? {
        guard let dictionary = value.as(DictionaryExprSyntax.self) else { return nil }
        guard case let .elements(elements) = dictionary.content else { return "[:]" }
        let pairs = elements.compactMap { element -> String? in
            guard let writtenKey = write(element.key, as: key),
                  let writtenValue = write(element.value, as: valueType) else { return nil }
            return "\(writtenKey): \(writtenValue)"
        }
        guard pairs.count == elements.count else { return nil }
        return "[\(pairs.joined(separator: ", "))]"
    }

    // MARK: - The package's own types

    /// A struct or an enum case, found by the path it printed: `Module.Bag(…)`, `Module.Bag.Mark.plain`.
    /// The module is dropped, since a test imports it.
    private func writeNominal(_ value: ExprSyntax) -> String? {
        let call = value.as(FunctionCallExprSyntax.self)
        if let call, call.trailingClosure != nil { return nil }
        guard let printed = Self.path(call?.calledExpression ?? value), printed.count > 1 else { return nil }
        let path = printed.dropFirst()
        let arguments = call.map { Array($0.arguments) }
        if let arguments, let shape = shapes[path.joined(separator: ".")] {
            return writeStruct(arguments, shape: shape).map { "\(path.joined(separator: "."))(\($0))" }
        }
        let owner = path.dropLast().joined(separator: ".")
        guard let shape = shapes[owner], let name = path.last else { return nil }
        return writeCase(name, arguments: arguments, shape: shape).map { "\(owner).\($0)" }
    }

    private static func path(_ expression: ExprSyntax) -> [String]? {
        if let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil {
            return [reference.baseName.text]
        }
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              let base = member.base.flatMap(path) else { return nil }
        return base + [member.declName.baseName.text]
    }

    private func writeStruct(_ arguments: [LabeledExprSyntax], shape: IndexedTypeShape) -> String? {
        // A constant is printed like any other member, and no initializer takes it. A computed one
        // is not known to come out the same again.
        let constants = shape.constantDefaults
        let passed = arguments.filter { constants[$0.label?.text ?? ""] == nil }
        guard shape.kind == .struct, !constants.values.contains(.computed),
              arguments.count == passed.count + constants.count,
              passed.map(\.label?.text) == shape.storedMembers.map(\.name),
              let labels = Self.constructionLabels(shape) else { return nil }
        return write(passed, labels: labels, typeNames: shape.storedMembers.map(\.typeName))
    }

    /// The labels of an initializer that takes exactly the stored members, else `nil`.
    private static func constructionLabels(_ shape: IndexedTypeShape) -> [String?]? {
        let members = shape.storedMembers
        guard shape.hasUserInit else {
            // The synthesized initializer is as narrow as the narrowest member.
            let hidden = members.contains { ["private", "fileprivate"].contains($0.accessLevel) }
            return hidden ? nil : members.map(\.name)
        }
        let candidates = shape.initializers
            .filter { !$0.isFailable && !$0.isThrowing && $0.parameters.map(\.typeName) == members.map(\.typeName) }
            .map { $0.parameters.map(\.label) }
        // By name first. `init(_ minutes: Int)` beside `init(seconds: Int)` is a conversion, and
        // only where it is the one choice does an unlabelled parameter stand for the single member.
        let names: [String?] = members.map(\.name)
        return candidates.first { $0 == names } ?? candidates.first { $0 == [nil] }
    }

    private func writeCase(_ name: String, arguments: [LabeledExprSyntax]?, shape: IndexedTypeShape) -> String? {
        guard shape.kind == .enum, let enumCase = shape.enumCases.first(where: { $0.name == name }) else { return nil }
        let payload = enumCase.associatedValues
        guard let arguments else { return payload.isEmpty ? name : nil }
        guard !payload.isEmpty, arguments.count == payload.count,
              zip(arguments, payload).allSatisfy({ $0.label == nil || $0.label?.text == $1.label }) else { return nil }
        return write(arguments, labels: payload.map(\.label), typeNames: payload.map(\.typeName))
            .map { "\(name)(\($0))" }
    }

    private func write(_ arguments: [LabeledExprSyntax], labels: [String?], typeNames: [String]) -> String? {
        var written: [String] = []
        for (argument, (label, typeName)) in zip(arguments, zip(labels, typeNames)) {
            guard let type = Self.initializer("let value: \(typeName) = 0")?.type,
                  let value = write(argument.expression, as: type) else { return nil }
            written.append(label.map { "\($0): \(value)" } ?? value)
        }
        return written.joined(separator: ", ")
    }
}
