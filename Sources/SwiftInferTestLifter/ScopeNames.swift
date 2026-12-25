import SwiftSyntax

/// The names bound by a pattern: `x`, `(x, y)`, `.some(var x)`.
private final class PatternNames: SyntaxVisitor {
    private(set) var all: Set<String> = []
    private(set) var variables: Set<String> = []

    override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
        all.insert(node.identifier.text)
        if node.isVariable { variables.insert(node.identifier.text) }
        return .skipChildren
    }
}

/// The names that a scope declares, so that a name is not taken for another scope's.
///
/// ```swift
/// let back = unpack(wire)
/// do { var back = other; back.normalize() }     // another `back`
/// #expect(back == value)
/// ```
struct ScopeNames {
    /// Every name, whether from a `let`, a `var` or a parameter.
    private(set) var all: Set<String> = []

    /// Those declared with `var`.
    private(set) var variables: Set<String> = []

    /// The types that some of them are declared to hold.
    private(set) var types: [String: Set<String>] = [:]

    /// The names declared by `node`, if it is a scope: its own statements', and those its header
    /// gives it (`if var x`, `for x in`, a closure's or a function's parameters).
    init(of node: Syntax) {
        if let closure = node.as(ClosureExprSyntax.self) {
            add(closure.signature)
            add(closure.statements)
        } else if let block = node.as(CodeBlockSyntax.self) {
            addHeader(of: block)
            add(block.statements)
        } else if let switchCase = node.as(SwitchCaseSyntax.self) {
            for item in switchCase.label.as(SwitchCaseLabelSyntax.self)?.caseItems ?? [] { add(item.pattern) }
            add(switchCase.statements)
        }
    }

    /// The names that `node` can use, declared from its scope out to `outermost`. The nearest
    /// declaration of a name wins.
    init(visibleFrom node: some SyntaxProtocol, upTo outermost: some SyntaxProtocol) {
        var current = node.parent
        while let scope = current {
            let names = Self(of: scope)
            variables.formUnion(names.variables.subtracting(all))
            types.merge(names.types.filter { !all.contains($0.key) }) { nearest, _ in nearest }
            all.formUnion(names.all)
            if scope.id == outermost.id { break }
            current = scope.parent
        }
    }

    /// The names that `node` can use, from its scope out to the method or closure of the test.
    init(around node: some SyntaxProtocol) {
        var outermost = Syntax(node)
        var current = node.parent
        while let scope = current, !scope.is(MemberBlockItemSyntax.self), !scope.is(SourceFileSyntax.self) {
            outermost = scope
            current = scope.parent
        }
        self.init(visibleFrom: node, upTo: outermost)
    }

    private mutating func add(_ statements: CodeBlockItemListSyntax) {
        for statement in statements {
            if let declaration = statement.item.as(VariableDeclSyntax.self) {
                for binding in declaration.bindings {
                    add(binding.pattern)
                    if let name = binding.pattern.as(IdentifierPatternSyntax.self) {
                        types[name.identifier.text] = binding.heldTypeNames
                    }
                }
            } else if let guarded = statement.item.as(GuardStmtSyntax.self) {
                add(guarded.conditions)
            }
        }
    }

    private mutating func addHeader(of block: CodeBlockSyntax) {
        if let branch = block.parent?.as(IfExprSyntax.self) {
            // An `else` can't use what the conditions bind.
            if branch.body.id == block.id { add(branch.conditions) }
        } else if let loop = block.parent?.as(WhileStmtSyntax.self) {
            add(loop.conditions)
        } else if let loop = block.parent?.as(ForStmtSyntax.self) {
            add(loop.pattern)
        } else if let function = block.parent?.as(FunctionDeclSyntax.self) {
            for parameter in function.signature.parameterClause.parameters {
                let name = (parameter.secondName ?? parameter.firstName).text
                all.insert(name)
                types[name] = Set([parameter.type.nominalName].compactMap(\.self))
            }
        }
    }

    private mutating func add(_ conditions: ConditionElementListSyntax) {
        for element in conditions {
            if let binding = element.condition.as(OptionalBindingConditionSyntax.self) {
                add(binding.pattern)
            } else if let match = element.condition.as(MatchingPatternConditionSyntax.self) {
                add(match.pattern)
            }
        }
    }

    private mutating func add(_ signature: ClosureSignatureSyntax?) {
        switch signature?.parameterClause {
        case .simpleInput(let parameters):
            all.formUnion(parameters.map(\.name.text))

        case .parameterClause(let clause):
            all.formUnion(clause.parameters.map { ($0.secondName ?? $0.firstName).text })

        case nil:
            break
        }
    }

    private mutating func add(_ pattern: PatternSyntax) {
        let collector = PatternNames(viewMode: .sourceAccurate)
        collector.walk(pattern)
        all.formUnion(collector.all)
        variables.formUnion(collector.variables)
    }
}

private extension IdentifierPatternSyntax {
    /// Whether the nearest `let` or `var` around this name is a `var`.
    var isVariable: Bool {
        var node = parent
        while let current = node {
            if let declaration = current.as(VariableDeclSyntax.self) {
                return declaration.bindingSpecifier.tokenKind == .keyword(.var)
            }
            if let condition = current.as(OptionalBindingConditionSyntax.self) {
                return condition.bindingSpecifier.tokenKind == .keyword(.var)
            }
            if let pattern = current.as(ValueBindingPatternSyntax.self) {
                return pattern.bindingSpecifier.tokenKind == .keyword(.var)
            }
            if current.is(CodeBlockItemSyntax.self) { return false }
            node = current.parent
        }
        return false
    }
}
