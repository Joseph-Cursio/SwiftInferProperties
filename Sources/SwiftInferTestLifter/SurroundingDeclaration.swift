import SwiftSyntax

private final class TypeNamer: SyntaxRewriter {
    private let name: (String) -> String

    init(name: @escaping (String) -> String) {
        self.name = name
        super.init()
    }

    override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
        let arguments = node.genericArgumentClause.map { visit($0) }
        let written = TokenSyntax.identifier(
            name(node.name.text), leadingTrivia: node.leadingTrivia, trailingTrivia: node.name.trailingTrivia
        )
        return TypeSyntax(node.with(\.name, written).with(\.genericArgumentClause, arguments))
    }
}

/// A declaration that code in a test file can name without anything in front.
struct SurroundingDeclaration {
    enum Place: Equatable {
        case file, code
        case type(String)
    }

    let declaration: DeclSyntax
    let place: Place
}

/// What a test file declares around a piece of its code.
///
/// The scan reads the sources only. A name in a test can mean something of the test's own: a helper of its suite,
/// or a `typealias Item = Shop.Item`, which an accepted law can't use from its own file.
extension SyntaxProtocol {

    /// Whether `name` is a helper that only the code around this one can call: a method or a stored closure of a
    /// type around it, or a function or a closure inside another function.
    func isLocalFunction(_ name: String) -> Bool {
        surroundingDeclarations.contains { found in
            if found.place == .file { return false }
            if let function = found.declaration.as(FunctionDeclSyntax.self) { return function.name.text == name }
            let bindings = found.declaration.as(VariableDeclSyntax.self)?.bindings
            return bindings?.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name } == true
        }
    }

    /// The type that `name` means here, as another file can write it. A name that the test file doesn't declare
    /// stays as it is.
    func typeName(for name: String) -> String {
        typeName(for: name, depth: 0)
    }

    private func typeName(for name: String, depth: Int) -> String {
        // An alias can name another one, and a broken file can go round in circles.
        guard depth < 8 else { return name }
        for found in surroundingDeclarations {
            if let alias = found.declaration.as(TypeAliasDeclSyntax.self), alias.name.text == name {
                let target = alias.initializer.value
                guard alias.genericParameterClause == nil, !target.is(FunctionTypeSyntax.self) else { return name }
                return target.namingTypes { alias.typeName(for: $0, depth: depth + 1) }
            }
            if found.declaration.asProtocol((any NamedDeclSyntax).self)?.name.text == name,
               found.declaration.isProtocol((any DeclGroupSyntax).self) {
                if case .type(let owner) = found.place { return owner + "." + name }
                return name
            }
        }
        return name
    }

    /// The declarations that code here can name without anything in front, the closest first.
    private var surroundingDeclarations: [SurroundingDeclaration] {
        let file = root.as(SourceFileSyntax.self)?.statements
        return sequence(first: Syntax(self), next: \.parent).flatMap { node -> [SurroundingDeclaration] in
            if let members = node.as(MemberBlockSyntax.self)?.members, let owner = node.parent?.declaredTypeName {
                let extensions = (file?.declarations ?? []).compactMap { $0.as(ExtensionDeclSyntax.self) }
                    .filter { $0.extendedType.trimmedDescription == owner }
                    .flatMap(\.memberBlock.members.declarations)
                return (members.declarations + extensions).map {
                    SurroundingDeclaration(declaration: $0, place: .type(owner))
                }
            }
            guard let statements = node.as(CodeBlockItemListSyntax.self) else { return [] }
            let isFile = statements.parent?.is(SourceFileSyntax.self) == true
            return statements.declarations.map {
                SurroundingDeclaration(declaration: $0, place: isFile ? .file : .code)
            }
        }
    }

    /// `Outer.Item` for the declaration of `Item` in `Outer`, or in an extension of it.
    private var declaredTypeName: String? {
        guard isProtocol((any DeclGroupSyntax).self) else { return nil }
        if let extended = self.as(ExtensionDeclSyntax.self) { return extended.extendedType.trimmedDescription }
        guard let name = asProtocol((any NamedDeclSyntax).self)?.name.text else { return nil }
        let outer = sequence(first: Syntax(self), next: \.parent).dropFirst().lazy.compactMap(\.declaredTypeName).first
        return outer.map { $0 + "." + name } ?? name
    }
}

extension TypeSyntax {

    /// This type with each name in it replaced: `[Shop.Item]` for `[Item]`.
    func namingTypes(_ name: @escaping (String) -> String) -> String {
        TypeNamer(name: name).rewrite(self).trimmedDescription
    }
}

private extension CodeBlockItemListSyntax {

    /// Those inside `#if` too, in every branch.
    var declarations: [DeclSyntax] {
        flatMap { item -> [DeclSyntax] in
            guard let declaration = item.item.as(DeclSyntax.self) else { return [] }
            guard let condition = declaration.as(IfConfigDeclSyntax.self) else { return [declaration] }
            return condition.clauses.flatMap {
                $0.elements?.as(CodeBlockItemListSyntax.self)?.declarations ?? []
            }
        }
    }
}

private extension MemberBlockItemListSyntax {

    var declarations: [DeclSyntax] {
        flatMap { member -> [DeclSyntax] in
            guard let condition = member.decl.as(IfConfigDeclSyntax.self) else { return [member.decl] }
            return condition.clauses.flatMap {
                $0.elements?.as(MemberBlockItemListSyntax.self)?.declarations ?? []
            }
        }
    }
}
