import SwiftSyntax

/// PROTOTYPE — the raw mutation signals collected from a single method
/// body, resolved against the enclosing type's stored fields in a second
/// pass (`ViewModelDiscoverer`). Kept signature-light: which identifiers
/// the body *assigns to*, which identifiers it calls a *mutator* on, and
/// which *self-methods* it calls (for transitive action detection).
struct ViewModelMethodSignals: Equatable {
    /// Root identifiers on the left of an assignment (`x = …`, `x += …`):
    /// `self.foo = y` and `foo = y` both record `foo`.
    var assignedRoots: Set<String> = []
    /// Receivers of a mutating member call (`foo.removeAll()`,
    /// `self.foo.append(…)` record `foo`).
    var mutatorCallReceivers: Set<String> = []
    /// Names of same-object method calls (`bar(…)` / `self.bar(…)` record
    /// `bar`) — used to mark a method as an action when it drives another
    /// action.
    var calledMethodNames: Set<String> = []
}

/// PROTOTYPE — curated set of standard-library / common mutating method
/// names. A call `storedField.<name>(…)` is treated as a state mutation.
/// Read-only members (`map`/`filter`/`contains`/`first`/…) are excluded,
/// so a method that only *queries* a collection is not mis-flagged as an
/// action. Extended as real corpora demand (the same conservative,
/// curated posture as the algebraic templates' vocabulary lists).
enum ViewModelMutatorNames {
    static let curated: Set<String> = [
        "removeAll", "append", "insert", "remove", "removeFirst", "removeLast",
        "popFirst", "popLast", "removeValue", "updateValue",
        "sort", "reverse", "shuffle", "swapAt",
        "toggle", "formUnion", "formIntersection", "formSymmetricDifference",
        "subtract", "subtractInPlace", "merge", "negate",
    ]
}

/// PROTOTYPE — walks one method body collecting `ViewModelMethodSignals`.
/// Single recursive pass; the parser leaves operators unfolded, so
/// assignments surface as `SequenceExprSyntax` containing an
/// `AssignmentExprSyntax` (`=`) or a compound-assign `BinaryOperatorExprSyntax`
/// (`+=`, `-=`, …).
final class ViewModelMethodBodyWalker: SyntaxVisitor {

    private(set) var signals = ViewModelMethodSignals()
    /// The part of `signals` found inside a task the method doesn't wait for.
    private(set) var taskSignals = ViewModelMethodSignals()
    private var taskDepth = 0

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        for (index, element) in elements.enumerated() where index > 0 {
            if Self.isAssignmentOperator(element),
               let root = root(of: elements[index - 1]) {
                record(root, in: \.assignedRoots)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if Self.startsTask(node) { taskDepth += 1 }
        let callee = node.calledExpression
        if let member = callee.as(MemberAccessExprSyntax.self) {
            // Backticks stripped, so a call matches the method the visitor names (#693).
            let methodName = member.declName.baseName.identifier?.name ?? member.declName.baseName.text
            if let base = member.base, ViewModelMutatorNames.curated.contains(methodName),
               let receiver = root(of: base) {
                // `foo.removeAll()` — foo is mutated.
                record(receiver, in: \.mutatorCallReceivers)
            } else if let base = member.base, isSelf(base) {
                // `self.bar(…)` — a same-object method call.
                record(methodName, in: \.calledMethodNames)
            }
        } else if let ref = callee.as(DeclReferenceExprSyntax.self) {
            // Bare `bar(…)` — a same-object method call (or a free
            // function; the second-pass intersection with the type's own
            // method names filters free functions out).
            record(ref.baseName.identifier?.name ?? ref.baseName.text, in: \.calledMethodNames)
        }
        return .visitChildren
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if Self.startsTask(node) { taskDepth -= 1 }
    }

    /// `load(into: &foo)` in a task writes `foo` there.
    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
        if taskDepth > 0, let root = root(of: node.expression) { record(root, in: \.assignedRoots) }
        return .visitChildren
    }

    // MARK: - Helpers

    private func root(of expr: ExprSyntax) -> String? {
        Self.rootIdentifier(of: taskDepth > 0 ? Self.simplified(expr) : expr)
    }

    private func isSelf(_ expr: ExprSyntax) -> Bool {
        (taskDepth > 0 ? Self.simplified(expr) : expr).as(DeclReferenceExprSyntax.self)?.baseName.text == "self"
    }

    /// `expr` without its `?`, `!` and subscripts: `self?.foo[0]?.bar` → `self.foo.bar`.
    ///
    /// For task code only, where `[weak self]` makes `self?` the usual spelling. A write missed there
    /// leaves the method looking safe to drive, and its verdict changes from run to run. A write found
    /// there only marks the method as one to leave out.
    private static func simplified(_ expr: ExprSyntax) -> ExprSyntax {
        if let chain = expr.as(OptionalChainingExprSyntax.self) { return simplified(chain.expression) }
        if let forced = expr.as(ForceUnwrapExprSyntax.self) { return simplified(forced.expression) }
        if let subscripted = expr.as(SubscriptCallExprSyntax.self) { return simplified(subscripted.calledExpression) }
        if let member = expr.as(MemberAccessExprSyntax.self), let base = member.base {
            return ExprSyntax(member.with(\.base, simplified(base)))
        }
        return expr
    }

    private func record(_ name: String, in kind: WritableKeyPath<ViewModelMethodSignals, Set<String>>) {
        signals[keyPath: kind].insert(name)
        if taskDepth > 0 { taskSignals[keyPath: kind].insert(name) }
    }

    /// `Task { … }`, `Task.detached { … }`, or `queue.async { … }`: calls that
    /// return before the closure they are given has run.
    private static func startsTask(_ call: FunctionCallExprSyntax) -> Bool {
        if isTask(call.calledExpression) { return true }
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base else {
            return false
        }
        let name = member.declName.baseName.text
        return isTask(base) || ["async", "asyncAfter", "addOperation"].contains(name)
    }

    /// `Task` or `Task<Void, Never>`.
    private static func isTask(_ expr: ExprSyntax) -> Bool {
        let named = expr.as(GenericSpecializationExprSyntax.self)?.expression ?? expr
        return named.as(DeclReferenceExprSyntax.self)?.baseName.text == "Task"
    }

    /// `true` for a plain `=` (`AssignmentExprSyntax`) or a compound
    /// assign (`+=`, `-=`, `*=`, …) — but NOT a comparison (`==`, `!=`,
    /// `<=`, `>=`).
    static func isAssignmentOperator(_ element: ExprSyntax) -> Bool {
        if element.is(AssignmentExprSyntax.self) { return true }
        guard let binary = element.as(BinaryOperatorExprSyntax.self) else { return false }
        let operatorText = binary.operator.text
        return operatorText.hasSuffix("=")
            && !["==", "!=", "<=", ">=", "==="].contains(operatorText)
    }

    /// The leftmost stored-field-relevant identifier of an expression.
    /// `foo` → `foo`; `self.foo` → `foo`; `self.foo.bar` → `foo`;
    /// `foo.bar` → `foo`; bare `self` / implicit-member `.x` → `nil`.
    static func rootIdentifier(of expr: ExprSyntax) -> String? {
        if let ref = expr.as(DeclReferenceExprSyntax.self) {
            let name = ref.baseName.text
            return name == "self" ? nil : name
        }
        if let member = expr.as(MemberAccessExprSyntax.self) {
            guard let base = member.base else { return nil }
            if base.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
                return member.declName.baseName.text
            }
            return rootIdentifier(of: base)
        }
        return nil
    }

    /// Run the walker over a method body. Read `signals` and `taskSignals` off the result.
    static func walking(_ body: CodeBlockSyntax) -> ViewModelMethodBodyWalker {
        let walker = ViewModelMethodBodyWalker()
        walker.walk(body)
        return walker
    }
}
