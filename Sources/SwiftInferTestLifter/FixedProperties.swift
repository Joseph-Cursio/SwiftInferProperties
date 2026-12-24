import SwiftSyntax

/// The properties that the type around a test declares and nothing can set: each `let`, and each
/// computed property without a setter.
///
/// A property the type doesn't declare is not one of them. It may be inherited, or be declared in
/// another file, and the test alone can't say how.
enum FixedProperties {

    static func names(around node: some SyntaxProtocol) -> Set<String> {
        var current = node.parent
        while let ancestor = current {
            if let type = ancestor.asProtocol(DeclGroupSyntax.self) {
                return type.memberBlock.members.reduce(into: []) { names, member in
                    guard let declaration = member.decl.as(VariableDeclSyntax.self) else { return }
                    let isLet = declaration.bindingSpecifier.tokenKind == .keyword(.let)
                    for binding in declaration.bindings where isLet || binding.hasOnlyAGetter {
                        if let name = binding.pattern.as(IdentifierPatternSyntax.self) {
                            names.insert(name.identifier.text)
                        }
                    }
                }
            }
            current = ancestor.parent
        }
        return []
    }
}

private extension PatternBindingSyntax {

    /// Whether this is `var codec: Codec { Codec() }`, or spells that out with `get`.
    var hasOnlyAGetter: Bool {
        switch accessorBlock?.accessors {
        case .getter:
            return true

        case .accessors(let accessors):
            return accessors.allSatisfy { $0.accessorSpecifier.tokenKind == .keyword(.get) }

        case nil:
            return false
        }
    }
}
