import SwiftSyntax

extension PatternBindingSyntax {

    /// The types that this binding says it holds, by name: both in `let codec: any Coding = Codec()`.
    /// Empty where only a type checker could tell, as in `let codec = makeCodec()`.
    var heldTypeNames: Set<String> {
        Set([typeAnnotation?.type.nominalName, initializer?.value.madeTypeName].compactMap(\.self))
    }
}

extension TypeSyntax {

    /// `Codec` for `Codec`, `Codec!`, `any Codec`, `Codec<Int>` and `Kit.Codec`. A collection of codecs
    /// is no codec.
    var nominalName: String? {
        if let name = self.as(IdentifierTypeSyntax.self) { return name.name.text }
        if let member = self.as(MemberTypeSyntax.self) { return member.name.text }
        if let optional = self.as(OptionalTypeSyntax.self) { return optional.wrappedType.nominalName }
        if let implicit = self.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            return implicit.wrappedType.nominalName
        }
        if let existential = self.as(SomeOrAnyTypeSyntax.self) { return existential.constraint.nominalName }
        if let attributed = self.as(AttributedTypeSyntax.self) { return attributed.baseType.nominalName }
        return nil
    }
}

private extension ExprSyntax {

    /// `Codec` for `Codec(rules)`, `Codec.init()`, `try Codec<Int>()`, `Kit.Codec()` and `Codec.shared`.
    var madeTypeName: String? {
        if let tried = self.as(TryExprSyntax.self) { return tried.expression.madeTypeName }
        if let awaited = self.as(AwaitExprSyntax.self) { return awaited.expression.madeTypeName }
        if let forced = self.as(ForceUnwrapExprSyntax.self) { return forced.expression.madeTypeName }
        if let call = self.as(FunctionCallExprSyntax.self) {
            let callee = call.calledExpression
            if let member = callee.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "init" {
                return member.base?.typeName
            }
            return callee.typeName
        }
        return self.as(MemberAccessExprSyntax.self)?.base?.typeName
    }

    /// The type this names, going by its capital letter.
    var typeName: String? {
        if let generic = self.as(GenericSpecializationExprSyntax.self) { return generic.expression.typeName }
        guard let name = trailingIdentifierName, name.first?.isUppercase == true else { return nil }
        return name
    }
}
