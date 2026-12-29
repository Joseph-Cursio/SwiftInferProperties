import SwiftSyntax

/// The types each type declaration of one file nests, read once: a type can have hundreds of methods.
final class EnclosingTypes {

    struct Names {
        let type: String
        let nested: [String]
    }

    private var known: [SyntaxIdentifier: Names] = [:]

    /// The names of `node` when it declares or extends a type.
    func names(of node: Syntax) -> Names? {
        guard let declaration = node.asProtocol(DeclGroupSyntax.self) else { return nil }
        if let names = known[node.id] { return names }
        let type = node.as(ExtensionDeclSyntax.self)?.extendedType.trimmedDescription ?? Self.typeName(node)
        guard let type else { return nil }
        let names = Names(type: type, nested: declaration.memberBlock.members.compactMap { Self.typeName($0.decl) })
        known[node.id] = names
        return names
    }

    private static func typeName(_ node: some SyntaxProtocol) -> String? {
        let isType = [
            .structDecl, .classDecl, .enumDecl, .actorDecl, .protocolDecl, .typeAliasDecl,
        ].contains(node.kind)
        return isType ? node.asProtocol(NamedDeclSyntax.self)?.name.text : nil
    }
}
