import SwiftSyntax

/// Spells a type's names as a caller outside the declaration must: `Mode` is `Buffer.Mode` when `Buffer`
/// declares it.
final class TypeQualifier: SyntaxRewriter {

    private var outerNames: [String: String] = [:]

    init(for parameter: FunctionParameterSyntax, in declarations: EnclosingTypes) {
        super.init()
        let enclosing = Array(sequence(first: Syntax(parameter), next: \.parent).compactMap(declarations.names))
        for (index, declaration) in enclosing.enumerated() {
            let path = enclosing[index...].reversed().map(\.type).joined(separator: ".")
            if index == 0 { outerNames["Self"] = path }
            for name in declaration.nested where outerNames[name] == nil { outerNames[name] = "\(path).\(name)" }
        }
    }

    override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
        let visited = super.visit(node)
        guard let path = outerNames[node.name.text], let name = visited.as(IdentifierTypeSyntax.self) else {
            return visited
        }
        return TypeSyntax(name.with(\.name, .identifier(path, trailingTrivia: name.name.trailingTrivia)))
    }
}
