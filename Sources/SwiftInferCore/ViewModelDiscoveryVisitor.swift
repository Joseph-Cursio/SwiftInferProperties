import SwiftEffectInference
import SwiftSyntax

/// PROTOTYPE — single-pass walker collecting per-type view-model info for
/// one source file. Tracks an enclosing-type stack so members in
/// `class` / `extension` blocks attribute to the right type name. The
/// `@Observable` / `ObservableObject` signal + the type's declaration
/// location are recorded only from the `ClassDeclSyntax` (extensions
/// can't add stored state or re-declare conformance for this purpose).
final class ViewModelDiscoveryVisitor: SyntaxVisitor {

    private(set) var collected: [String: RawTypeInfo] = [:]
    private let file: String
    private let converter: SourceLocationConverter
    /// The `#if` branches that the verifier's build leaves out.
    private let inactiveClauses: Set<SyntaxIdentifier>
    private var typeStack: [String] = []

    init(file: String, tree: SourceFileSyntax) {
        self.file = file
        self.converter = SourceLocationConverter(fileName: file, tree: tree)
        self.inactiveClauses = InactiveClauses.of(tree, conditions: InactiveClauses.conditions(forFile: file))
        super.init(viewMode: .sourceAccurate)
    }

    // MARK: - Type-stack maintenance

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        let name = node.name.text
        typeStack.append(name)
        let position = converter.location(
            for: node.name.positionAfterSkippingLeadingTrivia
        )
        let declaredAt = SourceLocation(
            file: file, line: position.line, column: position.column
        )
        // Recorded for *every* class (not gated on observability) — the
        // class-ness signal + conformance list convention recognition needs.
        collected[name, default: RawTypeInfo()].classLocation = declaredAt
        if let inherited = node.inheritanceClause?.inheritedTypes {
            collected[name, default: RawTypeInfo()].inheritedTypeNames
                .append(contentsOf: inherited.map(\.type.trimmedDescription))
        }
        if let observability = Self.observability(
            attributes: node.attributes,
            inheritanceClause: node.inheritanceClause
        ) {
            collected[name, default: RawTypeInfo()].observability = observability
            collected[name, default: RawTypeInfo()].declLocation = declaredAt
        }
        return .visitChildren
    }
    override func visitPost(_: ClassDeclSyntax) { typeStack.removeLast() }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        let extendedType = node.extendedType.trimmedDescription
        typeStack.append(extendedType)
        // A conformance can be declared on an extension (`extension Foo:
        // BarInput {}`) — fold it into the type's conformance list too.
        if let inherited = node.inheritanceClause?.inheritedTypes {
            collected[extendedType, default: RawTypeInfo()].inheritedTypeNames
                .append(contentsOf: inherited.map(\.type.trimmedDescription))
        }
        return .visitChildren
    }
    override func visitPost(_: ExtensionDeclSyntax) { typeStack.removeLast() }

    // Push struct/enum/actor too, so their members aren't mis-attributed
    // to an enclosing view-model type. They never set `observability`.
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        typeStack.append(node.name.text); return .visitChildren
    }
    override func visitPost(_: StructDeclSyntax) { typeStack.removeLast() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        typeStack.append(node.name.text); return .visitChildren
    }
    override func visitPost(_: EnumDeclSyntax) { typeStack.removeLast() }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        typeStack.append(node.name.text); return .visitChildren
    }
    override func visitPost(_: ActorDeclSyntax) { typeStack.removeLast() }

    // MARK: - Stored properties (State)

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let typeName = typeStack.last else { return .skipChildren }
        let modifiers = node.modifiers.map(\.name.text)
        if modifiers.contains("static") || modifiers.contains("class") {
            return .skipChildren
        }
        let isMutable = node.bindingSpecifier.text == "var"
        // `private(set)` carries a detail and leaves the getter readable.
        let isPrivate = node.modifiers.contains {
            ["private", "fileprivate"].contains($0.name.text) && $0.detail == nil
        }
        let isObservationIgnored = node.attributes.contains { attribute in
            attribute.as(AttributeSyntax.self)?
                .attributeName.trimmedDescription == "ObservationIgnored"
        }
        for binding in node.bindings {
            recordSetter(of: binding, in: typeName)
            guard Self.isStored(binding),
                  let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else {
                continue
            }
            let typeText = binding.typeAnnotation?.type.trimmedDescription ?? "?"
            collected[typeName, default: RawTypeInfo()].rawFields.append(
                RawStoredField(
                    name: pattern.identifier.text,
                    typeText: typeText,
                    isMutable: isMutable,
                    isObservationIgnored: isObservationIgnored,
                    hasDefault: binding.initializer != nil,
                    isPrivate: isPrivate,
                    unannotatedInitializer: binding.typeAnnotation == nil
                        ? binding.initializer?.value.trimmedDescription : nil
                )
            )
        }
        return .skipChildren
    }

    /// What assigning the property runs besides storing the value: its
    /// `set` / `_modify`, or its `willSet` / `didSet`.
    private func recordSetter(of binding: PatternBindingSyntax, in typeName: String) {
        guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              case let .accessors(accessors)? = binding.accessorBlock?.accessors else { return }
        for accessor in accessors
        where ["set", "_modify", "willSet", "didSet"].contains(accessor.accessorSpecifier.text) {
            guard let body = accessor.body else { continue }
            collected[typeName, default: RawTypeInfo()].setters.append(
                RawSetter(property: name, body: rawBody(body))
            )
        }
    }

    private func rawBody(_ body: CodeBlockSyntax) -> RawBody {
        let walker = ViewModelMethodBodyWalker.walking(body)
        return RawBody(file: file, signals: walker.signals, taskSignals: walker.taskSignals)
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let typeName = typeStack.last else { return .skipChildren }
        let parameters = node.signature.parameterClause.parameters.map { param -> ViewModelInitParameter in
            let label = param.firstName.text
            return ViewModelInitParameter(
                label: label == "_" ? nil : label,
                typeText: param.type.trimmedDescription
            )
        }
        collected[typeName, default: RawTypeInfo()].declaredInits.append(parameters)
        return .skipChildren
    }

    // MARK: - Methods (Action alphabet candidates)

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let typeName = typeStack.last else { return .skipChildren }
        let modifiers = node.modifiers.map(\.name.text)
        if modifiers.contains("static") || modifiers.contains("class") {
            return .skipChildren
        }
        // Need a body to analyse mutation; protocol requirements / stubs skip.
        guard let body = node.body else { return .skipChildren }

        let effects = node.signature.effectSpecifiers
        let parameters = node.signature.parameterClause.parameters
        let parameterTypes = parameters.map(\.type.trimmedDescription)
        let firstLabel = parameters.first.map(\.firstName.text)
        // Full label+type per position. `firstName` is the external
        // argument label (`_` ⇒ no label / positional).
        let actionParameters = parameters.map { param in
            let label = param.firstName.text
            return ViewModelActionParameter(
                label: label == "_" ? nil : label,
                typeText: param.type.trimmedDescription
            )
        }
        let method = RawMethod(
            // The identifier, not its spelling: ``func `add`()`` and `func add(x:)` are one name
            // (#693). `TokenSyntax.text` keeps the backticks; an operator has no identifier.
            name: node.name.identifier?.name ?? node.name.text,
            parameterTypes: parameterTypes,
            firstParameterLabel: (firstLabel == "_") ? nil : firstLabel,
            parameters: actionParameters,
            isAsync: effects?.asyncSpecifier != nil,
            isThrows: effects?.throwsClause != nil,
            isClockDeterministic: EffectAnnotationParser.isClockDeterministic(declaration: node),
            isPrivate: Self.isPrivate(node),
            obstacles: declaredObstacles(of: node),
            body: rawBody(body)
        )
        collected[typeName, default: RawTypeInfo()].methods.append(method)
        return .skipChildren
    }

    // MARK: - Detection helpers

    /// `private` or `fileprivate`, by its own modifier or, when it has none, its extension's.
    static func isPrivate(_ method: FunctionDeclSyntax) -> Bool {
        ["private", "fileprivate"].contains(accessLevel(of: method))
    }

    /// The obstacles that show in the declaration. `resolveActions` adds the one that takes the body.
    private func declaredObstacles(of method: FunctionDeclSyntax) -> Set<ViewModelActionObstacle> {
        var obstacles: Set<ViewModelActionObstacle> = []
        if !["public", "open"].contains(Self.accessLevel(of: method)) { obstacles.insert(.notPublic) }
        if UncallableDeclaration.isWithdrawn(method) { obstacles.insert(.unavailable) }
        if isInactive(method) { obstacles.insert(.notCompiled) }
        // An `async` action is driven with `await`, which can reach the actor.
        if method.signature.effectSpecifiers?.asyncSpecifier == nil, let actor = Self.globalActor(of: method) {
            obstacles.insert(actor == "MainActor" ? .mainActor : .globalActor)
        }
        return obstacles
    }

    private func isInactive(_ method: FunctionDeclSyntax) -> Bool {
        guard !inactiveClauses.isEmpty else { return false }
        return sequence(first: Syntax(method), next: \.parent).contains { inactiveClauses.contains($0.id) }
    }

    /// By its own isolation or, when it has none, its extension's.
    private static func globalActor(of method: FunctionDeclSyntax) -> String? {
        if let own = FunctionScannerVisitor.globalActor(of: method.attributes) { return own }
        if method.modifiers.contains(where: { $0.name.text == "nonisolated" }) { return nil }
        return enclosingExtension(of: method).flatMap { FunctionScannerVisitor.globalActor(of: $0.attributes) }
    }

    private static func accessLevel(of method: FunctionDeclSyntax) -> String {
        let levels: Set<String> = ["private", "fileprivate", "internal", "package", "public", "open"]
        func level(in modifiers: DeclModifierListSyntax?) -> String? {
            modifiers?.first { levels.contains($0.name.text) }?.name.text
        }
        return level(in: method.modifiers) ?? level(in: enclosingExtension(of: method)?.modifiers) ?? "internal"
    }

    private static func enclosingExtension(of method: FunctionDeclSyntax) -> ExtensionDeclSyntax? {
        var ancestor = method.parent
        while let node = ancestor, !node.isProtocol(DeclGroupSyntax.self) { ancestor = node.parent }
        return ancestor?.as(ExtensionDeclSyntax.self)
    }

    /// `@Observable` macro attribute, or `: ObservableObject` conformance.
    static func observability(
        attributes: AttributeListSyntax,
        inheritanceClause: InheritanceClauseSyntax?
    ) -> ViewModelObservability? {
        for attribute in attributes {
            if let attr = attribute.as(AttributeSyntax.self),
               attr.attributeName.trimmedDescription == "Observable" {
                return .observableMacro
            }
        }
        if let inherited = inheritanceClause?.inheritedTypes {
            for type in inherited where type.type.trimmedDescription == "ObservableObject" {
                return .observableObject
            }
        }
        return nil
    }

    /// A binding is stored if it has no accessor block, or only
    /// `willSet`/`didSet` observers (a computed `get` makes it derived).
    static func isStored(_ binding: PatternBindingSyntax) -> Bool {
        guard let accessorBlock = binding.accessorBlock else { return true }
        switch accessorBlock.accessors {
        case .getter:
            return false  // `var x: T { … }` — computed

        case let .accessors(list):
            return list.allSatisfy { accessor in
                let kind = accessor.accessorSpecifier.text
                return kind == "willSet" || kind == "didSet"
            }
        }
    }
}
