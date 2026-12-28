import SwiftSyntax

/// Spells a type's names as a caller outside the declaration must: `Mode` is `Buffer.Mode` when `Buffer`
/// declares it.
final class TypeQualifier: SyntaxRewriter {

    private var outerNames: [String: String] = [:]

    init(for parameter: FunctionParameterSyntax) {
        super.init()
        let enclosing = Array(sequence(first: Syntax(parameter), next: \.parent).compactMap(Self.typeAndMembers))
        for (index, declaration) in enclosing.enumerated() {
            let path = enclosing[index...].reversed().map(\.name).joined(separator: ".")
            if index == 0 { outerNames["Self"] = path }
            for member in declaration.members.members {
                guard let name = Self.typeName(member.decl), outerNames[name] == nil else { continue }
                outerNames[name] = "\(path).\(name)"
            }
        }
    }

    override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
        let visited = super.visit(node)
        guard let path = outerNames[node.name.text], let name = visited.as(IdentifierTypeSyntax.self) else {
            return visited
        }
        return TypeSyntax(name.with(\.name, .identifier(path, trailingTrivia: name.name.trailingTrivia)))
    }

    private static func typeAndMembers(_ node: Syntax) -> (name: String, members: MemberBlockSyntax)? {
        if let type = node.as(ExtensionDeclSyntax.self) {
            return (type.extendedType.trimmedDescription, type.memberBlock)
        }
        guard let type = node.asProtocol(DeclGroupSyntax.self), let name = typeName(node) else { return nil }
        return (name, type.memberBlock)
    }

    private static func typeName(_ node: some SyntaxProtocol) -> String? {
        let isType = [
            .structDecl, .classDecl, .enumDecl, .actorDecl, .protocolDecl, .typeAliasDecl,
        ].contains(node.kind)
        return isType ? node.asProtocol(NamedDeclSyntax.self)?.name.text : nil
    }
}
