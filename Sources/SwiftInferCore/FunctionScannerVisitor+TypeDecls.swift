import PropertyLawCore
import SwiftSyntax

extension FunctionScannerVisitor {

    /// Build a `TypeDecl` from a type-bearing decl's name, kind,
    /// inheritance clause, introducer keyword, and member block.
    /// Centralizes inheritance-clause parsing, location calculation,
    /// and the M4.1 member-block inspection (stored properties, user-
    /// declared init, user-declared `gen()`).
    func makeTypeDecl(
        name: String,
        kind: TypeDecl.Kind,
        inheritanceClause: InheritanceClauseSyntax?,
        keywordToken: TokenSyntax,
        memberBlock: MemberBlockSyntax,
        genericParameterClause: GenericParameterClauseSyntax? = nil,
        isConditionalExtension: Bool = false,
        modifiers: DeclModifierListSyntax? = nil,
        attributes: AttributeListSyntax? = nil,
        requirementClause: GenericWhereClauseSyntax? = nil
    ) -> TypeDecl {
        let position = keywordToken.positionAfterSkippingLeadingTrivia
        let sourceLocation = converter.location(for: position)
        let location = SourceLocation(
            file: file,
            line: sourceLocation.line,
            column: sourceLocation.column
        )
        // hasUserInit: extensions don't suppress synthesised memberwise
        // init even when they declare an init, so the strategist
        // contract per `DerivationStrategy.swift:147` requires we leave
        // it false for extension records regardless of body content.
        let hasUserInit = (kind == .extension) ? false : MemberBlockInspector.hasUserInit(in: memberBlock)
        // storedMembers: extensions can't add stored properties to a
        // struct (compile error), so always empty for `.extension`.
        let storedMembers = (kind == .extension) ? [] : MemberBlockInspector.storedMembers(in: memberBlock)
        // M14.0 — enumCaseNames: populated for primary enum decls AND
        // extensions that add cases to a same-name enum. Other kinds
        // (.struct / .class / .actor) get [] — they can't declare
        // `case` members. The M14.1 detector unions cases across
        // primary + extension records keyed by `name`.
        let enumCaseNames: [String]
        let enumCases: [EnumCase]
        switch kind {
        case .enum, .extension:
            enumCaseNames = MemberBlockInspector.enumCaseNames(in: memberBlock)
            enumCases = MemberBlockInspector.enumCases(in: memberBlock)

        // `.protocol` joins these: a protocol cannot declare `case` members either.
        case .struct, .class, .actor, .protocol:
            enumCaseNames = []
            enumCases = []
        }
        // Tier 6 — init signatures captured for structs and classes (the kinds the
        // strategist lifts an init generator through, via `TypeShapeBuilder`'s
        // `primary.initializers`; a class derives only when it declares `Sendable`,
        // SwiftPropertyLaws 4.9.0) AND for extensions, whose
        // records `TypeShapeBuilder` never reads for inits but which carry the
        // idiomatic `init(from: Decoder)` half of a custom `Codable` conformance
        // (`CodableRoundTripTemplate`). `InitializerDecodeSynthesizer` stays
        // struct-gated, so extension inits reach only the codable-round-trip
        // recogniser, which hard-filters to `Decoder`-typed inits.
        let records = (kind == .struct || kind == .class || kind == .extension)
            ? MemberBlockInspector.initializerRecords(in: memberBlock, owner: name)
            : []
        return TypeDecl(
            name: name,
            kind: kind,
            inheritedTypes: Self.inheritedTypes(inheritanceClause, requirementClause),
            location: location,
            hasUserGen: MemberBlockInspector.hasUserGen(in: memberBlock),
            storedMembers: storedMembers,
            constantDefaults: (kind == .extension) ? [:] : MemberBlockInspector.constantDefaults(in: memberBlock),
            hasUserInit: hasUserInit,
            enumCaseNames: enumCaseNames,
            initializers: records.map(\.signature),
            initializerCallees: records.map(\.callees),
            enumCases: enumCases,
            // `typeStack` holds the enclosing types and is pushed *after* this
            // call, so it is exactly the prefix for the decl being built. An
            // extension at file scope sees an empty stack and keeps whatever
            // spelling the source used (`extension Foo.Bar` is already
            // qualified); Swift forbids nested extensions, so there is no case
            // where an extension picks up a spurious prefix.
            qualifiedName: (typeStack + [name]).joined(separator: "."),
            genericParameters: Self.genericParameters(in: genericParameterClause),
            associatedTypeNames: Self.associatedTypeNames(in: memberBlock),
            isConditionalExtension: isConditionalExtension,
            // Reuses `access(of:)` rather than re-reading the modifier list, so the record and
            // the `enclosingTypeAccess` stack cannot disagree about what `private` means.
            // `@testable` raises `internal` to public and leaves `private`/`fileprivate` alone,
            // so only `.notVisibleToTests` answers no.
            isVisibleToTestableImport: modifiers
                .map { Self.access(of: $0) != .notVisibleToTests } ?? true,
            isFilePrivate: isFilePrivate(modifiers),
            isInsideCode: Self.isInsideCode(memberBlock),
            extendedTypeName: extendedTypeName,
            attributeNames: Self.attributeNames(in: attributes),
            isNonisolated: modifiers.map(Self.declaresNonisolated) ?? false,
            declaresNonisolatedInitializer: memberBlock.members.contains { member in
                member.decl.as(InitializerDeclSyntax.self).map { Self.declaresNonisolated($0.modifiers) } ?? false
            }
        )
    }

    /// Whether a declaration with `modifiers`, where the walk is now, can be named in its own file only.
    private func isFilePrivate(_ modifiers: DeclModifierListSyntax?) -> Bool {
        modifiers.map { Self.access(of: $0) } == .notVisibleToTests
            || enclosingTypeAccess.contains { $0.access == .notVisibleToTests }
    }

    /// What a declaration lists after the colon. `protocol P where Self: Equatable` says the same as
    /// `protocol P: Equatable`.
    private static func inheritedTypes(
        _ clause: InheritanceClauseSyntax?, _ requirements: GenericWhereClauseSyntax?
    ) -> [String] {
        let listed = clause?.inheritedTypes.map(\.type.trimmedDescription) ?? []
        return listed + (requirements?.requirements ?? []).compactMap { entry in
            guard case let .conformanceRequirement(requirement) = entry.requirement,
                  requirement.leftType.trimmedDescription == "Self" else { return nil }
            return requirement.rightType.trimmedDescription
        }
    }

    private static func associatedTypeNames(in members: MemberBlockSyntax) -> [String] {
        members.members.compactMap { $0.decl.as(AssociatedTypeDeclSyntax.self)?.name.text }
    }

    /// Whether `node` is inside an initializer, an accessor or a closure. The bodies of functions are never
    /// walked.
    static func isInsideCode(_ node: some SyntaxProtocol) -> Bool {
        var ancestor = node.parent
        while let current = ancestor {
            if current.is(CodeBlockSyntax.self) || current.is(AccessorBlockSyntax.self)
                || current.is(ClosureExprSyntax.self) { return true }
            ancestor = current.parent
        }
        return false
    }

    /// The names `TypeDecl.attributeNames` records: each attribute as written, without `@` or
    /// arguments, and `#if` for an entry the build configuration decides.
    static func attributeNames(in attributes: AttributeListSyntax?) -> [String] {
        attributes?.map { element in
            guard case let .attribute(attribute) = element else { return "#if" }
            return attribute.attributeName.trimmedDescription
        } ?? []
    }

    /// The parameters a `<…>` clause binds, as written. Shared by the type path and the function
    /// path so a generic function records its own parameters in exactly the shape a generic type
    /// does — `GenericSubjectGate` reads both through one type, and two parsers would drift (#497).
    static func genericParameters(
        in clause: GenericParameterClauseSyntax?
    ) -> [TypeDecl.GenericParameter] {
        clause?.parameters.map {
            TypeDecl.GenericParameter(
                name: $0.name.text,
                constraint: $0.inheritedType?.trimmedDescription
            )
        } ?? []
    }
}
