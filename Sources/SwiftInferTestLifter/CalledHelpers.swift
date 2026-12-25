import SwiftSyntax

/// A call that may be to a helper of the test's: `resetCodec()`, or `self.resetCodec()`.
struct HelperCall: Hashable {
    let name: String

    /// Whether it is written with `self` or `Self`, and so can't be to a function inside the test.
    let isMember: Bool

    init?(_ call: FunctionCallExprSyntax) {
        if let function = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            name = function.baseName.text
            isMember = false
        } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.propertyOfSelf != nil {
            name = member.declName.baseName.text
            isMember = true
        } else {
            return nil
        }
    }
}

/// What the functions that a test calls change, for those declared where the test can be read: in the
/// test, in the type around it, or in an extension of that type in the same file.
///
/// ```swift
/// func resetCodec() { codec.reset() }
///
/// @Test func roundTrip() {
///     let wire = codec.pack(value)
///     resetCodec()
///     #expect(codec.unpack(wire) == value)    // not the codec that packed it
/// }
/// ```
///
/// A helper declared anywhere else changes something unseen, and is taken to change nothing.
final class CalledHelpers {

    /// The methods of the types looked at so far, by name. A suite has many tests, and each looks in
    /// the same type.
    private var methods: [SyntaxIdentifier: [String: [FunctionDeclSyntax]]] = [:]

    /// What each helper method was found to change. A function inside a test is not kept: it changes
    /// that test's own names.
    private var known: [SyntaxIdentifier: Set<String>] = [:]

    /// The functions being read for one call of the test's. Each is read once for it, however many of
    /// the others call it.
    private var reading: Set<SyntaxIdentifier> = []

    /// The names that `call` changes, as the test would write them: `self.codec` for a property, and
    /// the plain name for a variable of the test's that a function inside it changes.
    func changes(by call: HelperCall, around node: some SyntaxProtocol, in context: TestContext) -> Set<String> {
        // Which of several overloads is called isn't known, so each of them counts.
        declarations(of: call, around: node).reduce(into: []) { changed, function in
            changed.formUnion(changes(by: function, in: context))
        }
    }

    private func changes(by function: FunctionDeclSyntax, in context: TestContext) -> Set<String> {
        if let changed = known[function.id] { return changed }
        let isCalledByTest = reading.isEmpty
        guard let body = function.body, reading.insert(function.id).inserted else { return [] }
        defer { if isCalledByTest { reading = [] } }

        let isMember = function.parent?.is(MemberBlockItemSyntax.self) == true
        var changed: Set<String> = []
        for item in body.statements {
            let own = ScopeNames(visibleFrom: item, upTo: body)
            let declared = isMember ? own : ScopeNames(around: item)
            for name in ChangedNames.changed(by: item, declared: declared, in: context)
            where !own.all.contains(name) {
                let isPlain = !name.contains(".") && name != "self"
                changed.insert(isMember && isPlain ? "\(function.isStatic ? "Self" : "self").\(name)" : name)
            }
        }
        // For a function read on another's behalf, those already being read are missing from the answer.
        if isCalledByTest, isMember { known[function.id] = changed }
        return changed
    }

    /// The functions that `call` may be to, from the nearest scope that declares one of that name.
    private func declarations(of call: HelperCall, around node: some SyntaxProtocol) -> [FunctionDeclSyntax] {
        var current = node.parent
        while let scope = current {
            if let type = scope.asProtocol(DeclGroupSyntax.self) {
                if let found = members(of: type)[call.name] { return found }
            } else if !call.isMember, let statements = scope.as(CodeBlockItemListSyntax.self),
                      // A function at the top of a file sees none of the test's names.
                      statements.parent?.is(SourceFileSyntax.self) == false {
                let found = statements
                    .compactMap { $0.item.as(FunctionDeclSyntax.self) }
                    .filter { $0.name.text == call.name }
                if !found.isEmpty { return found }
            }
            current = scope.parent
        }
        return []
    }

    private func members(of type: any DeclGroupSyntax) -> [String: [FunctionDeclSyntax]] {
        if let remembered = methods[type.id] { return remembered }
        var groups: [any DeclGroupSyntax] = [type]
        if let name = type.typeName, let file = type.root.as(SourceFileSyntax.self) {
            groups += file.statements
                .compactMap { $0.item.asProtocol(DeclGroupSyntax.self) }
                .filter { $0.id != type.id && $0.typeName == name }
        }
        let functions = groups.flatMap { group in
            group.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        }
        let found = Dictionary(grouping: functions, by: \.name.text)
        methods[type.id] = found
        return found
    }
}

private extension FunctionDeclSyntax {
    var isStatic: Bool {
        modifiers.contains { [.keyword(.static), .keyword(.class)].contains($0.name.tokenKind) }
    }
}

private extension DeclGroupSyntax {
    /// `CodecTests`, for the type and for its extensions.
    var typeName: String? {
        if let named = asProtocol(NamedDeclSyntax.self) { return named.name.text }
        return self.as(ExtensionDeclSyntax.self)?.extendedType.trimmedDescription
    }
}
