import SwiftSyntax

/// Whether a call written in another file can only mean this function, as far as its declaration tells.
///
/// Swift doesn't report a function it can't call when something else can take the call: it runs that
/// instead. So a call that passes defaults is written only for a function with nothing to hide it.
/// `DeclaredNames` is the second check, for what else has the name.
extension FunctionDeclSyntax {

    /// Nothing hides this function, and at most one type is around it. The program writes a nested type's
    /// bare name, which can only mean another type.
    var isPlainlyDeclared: Bool { enclosingTypes.count <= 1 && !isHidden }

    /// Whether Swift can run another declaration of this name, where there is one, for a call that fits
    /// this function: something hides it, or its type is generic, so that a call names no single type.
    var mayBePassedOver: Bool {
        isHidden || enclosingTypes.contains {
            $0.asProtocol(WithGenericParametersSyntax.self)?.genericParameterClause != nil
                || $0.as(ExtensionDeclSyntax.self)?.genericWhereClause != nil
        }
    }

    /// Whether a call needs no instance, as for a free or static function.
    var isCalledWithoutInstance: Bool {
        enclosingTypes.isEmpty
            || modifiers.contains { [.keyword(.static), .keyword(.class)].contains($0.name.tokenKind) }
    }

    /// The type declarations and extensions around this function, innermost first.
    private var enclosingTypes: [Syntax] {
        sequence(first: Syntax(self), next: \.parent).filter { $0.isProtocol(DeclGroupSyntax.self) }
    }

    /// Whether there is a `private`, `@available`, `@_spi` or other underscored attribute, `#if` or body on
    /// this function or around it.
    private var isHidden: Bool {
        !sequence(first: Syntax(self), next: \.parent).allSatisfy { node in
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

extension SyntaxProtocol {

    /// Whether this declaration is public by its own words, or by those of the extension it is a member of.
    /// The types around it can still hide it. `@_spi` hides it from a plain `import`.
    var isDeclaredPublic: Bool {
        let around = sequence(first: Syntax(self), next: \.parent).dropFirst()
        let extended = around.first { $0.isProtocol(DeclGroupSyntax.self) }?.as(ExtensionDeclSyntax.self)
        guard !isSPI, extended?.isSPI != true else { return false }
        let access = asProtocol(WithModifiersSyntax.self)?.modifiers.map(\.name.tokenKind) ?? []
        if access.contains(.keyword(.public)) || access.contains(.keyword(.open)) { return true }
        let narrower: [TokenKind] = [.internal, .package, .fileprivate, .private].map { .keyword($0) }
        // An extension's access is its members' default.
        return extended?.isDeclaredPublic == true && !access.contains(where: narrower.contains)
    }

    private var isSPI: Bool {
        asProtocol(WithAttributesSyntax.self)?.attributes.contains {
            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "_spi"
        } == true
    }
}
