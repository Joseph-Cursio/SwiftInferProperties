import SwiftSyntax

/// Whether a call written in another file can only mean this function, as far as its declaration tells.
///
/// Swift doesn't report a function it can't call when something else can take the call: it runs that
/// instead. So a call that passes defaults is written only for a function with nothing to hide it.
/// `DeclaredNames` is the second check, for what else has the name.
extension FunctionDeclSyntax {

    /// No `private`, `@available`, `@_spi` or other underscored attribute, `#if` or body, on this function
    /// or around it, and at most one type. The program writes a nested type's bare name, which can only
    /// mean another type.
    var isPlainlyDeclared: Bool {
        let around = Array(sequence(first: Syntax(self), next: \.parent))
        return around.count { $0.isProtocol(DeclGroupSyntax.self) } <= 1 && around.allSatisfy { node in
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

    /// Whether a file that imports the module without `@testable` can write `Type.name(…)` and mean this
    /// function: it is public, as is the type around it, and it is free or static.
    var isPublicWithoutInstance: Bool {
        let access = modifiers.map(\.name.tokenKind)
        let isPublic = access.contains(.keyword(.public)) || access.contains(.keyword(.open))
        let enclosing = sequence(first: Syntax(self), next: \.parent).lazy
            .compactMap { $0.asProtocol(DeclGroupSyntax.self) }.first
        guard let enclosing else { return isPublic }
        guard access.contains(.keyword(.static)) || access.contains(.keyword(.class)) else { return false }
        let enclosingAccess = enclosing.modifiers.map(\.name.tokenKind)
        let isEnclosingPublic = enclosingAccess.contains(.keyword(.public)) || enclosingAccess.contains(.keyword(.open))
        // An extension's access is only its members' default.
        guard enclosing.is(ExtensionDeclSyntax.self) else { return isPublic && isEnclosingPublic }
        let isNarrowed = access.contains(.keyword(.internal)) || access.contains(.keyword(.package))
        return isPublic || (isEnclosingPublic && !isNarrowed)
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
