import SwiftSyntax

/// Whether a call written in another file can only mean this function, as far as its declaration tells.
///
/// Swift doesn't report a function it can't call when something else can take the call: it runs that
/// instead. So a call that passes defaults is written only for a function with nothing to hide it.
/// `DeclaredNames` is the second check, for what else has the name.
extension FunctionDeclSyntax {

    /// No `private`, `@available`, `@_spi` or other underscored attribute, `#if` or body, on this function
    /// or around it.
    var isPlainlyDeclared: Bool {
        sequence(first: Syntax(self), next: \.parent).allSatisfy { node in
            switch node.kind {
            case .functionDecl:
                node.id == id && !Self.isHidden(node)

            case .structDecl, .classDecl, .enumDecl, .actorDecl, .extensionDecl:
                !Self.isHidden(node)

            case .memberBlock, .memberBlockItemList, .memberBlockItem, .codeBlockItemList, .codeBlockItem, .sourceFile:
                true

            default:
                false
            }
        }
    }

    /// Whether a file that imports the module without `@testable` sees the function. The types around it
    /// must be public too, or the call doesn't compile.
    var isDeclaredPublic: Bool {
        let access = modifiers.map(\.name.tokenKind)
        if access.contains(.keyword(.public)) || access.contains(.keyword(.open)) { return true }
        // An extension's access is its members' default.
        let enclosing = sequence(first: Syntax(self), next: \.parent).dropFirst().lazy
            .compactMap { $0.asProtocol(DeclGroupSyntax.self) }.first
        return !access.contains(.keyword(.internal)) && !access.contains(.keyword(.package))
            && enclosing?.is(ExtensionDeclSyntax.self) == true
            && enclosing?.modifiers.contains { $0.name.tokenKind == .keyword(.public) } == true
    }

    private static func isHidden(_ node: Syntax) -> Bool {
        let modifiers = node.asProtocol(WithModifiersSyntax.self)?.modifiers.map(\.name.tokenKind) ?? []
        let attributes = node.asProtocol(WithAttributesSyntax.self)?.attributes ?? []
        return modifiers.contains(.keyword(.private)) || modifiers.contains(.keyword(.fileprivate))
            || attributes.contains { element in
                guard let name = element.as(AttributeSyntax.self)?.attributeName.trimmedDescription else { return true }
                return name == "available" || name.hasPrefix("_")
            }
    }
}
