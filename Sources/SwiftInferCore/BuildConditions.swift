import SwiftIfConfig
import SwiftParser
import SwiftSyntax

/// What a `#if` condition is on this build: true, false, or undecided when that hangs on something the
/// tool can't know.
final class BuildConditions {

    private let known: ManifestConditions?
    private var questions: [String: ConditionState] = [:]

    init(_ known: ManifestConditions?) { self.known = known }

    func state(of condition: ExprSyntax) -> ConditionState {
        if let sequence = condition.as(SequenceExprSyntax.self) { return state(of: Array(sequence.elements)) }
        if let group = condition.as(TupleExprSyntax.self), group.elements.count == 1, let only = group.elements.first {
            return state(of: only.expression)
        }
        if let negated = condition.as(PrefixOperatorExprSyntax.self), negated.operator.text == "!" {
            return state(of: negated.expression).negated
        }
        return answer(to: condition.trimmedDescription)
    }

    /// `a && b || c`, as the parser leaves it: values with operators between them. `&&` binds tighter.
    private func state(of elements: [ExprSyntax]) -> ConditionState {
        func parts(_ elements: [ExprSyntax], between name: String) -> [[ExprSyntax]] {
            elements.split { $0.as(BinaryOperatorExprSyntax.self)?.operator.text == name }.map(Array.init)
        }
        let either = parts(elements, between: "||")
        if either.count > 1 { return either.map(state(of:)).reduce(.unset) { $0.or($1) } }
        let all = parts(elements, between: "&&")
        if all.count > 1 { return all.map(state(of:)).reduce(.set) { $0.and($1) } }
        guard elements.count == 1, let only = elements.first else { return .undecided }
        return state(of: only)
    }

    /// One question, such as `os(macOS)`: undecided if the answer moves with the unknowns.
    private func answer(to question: String) -> ConditionState {
        if let answered = questions[question] { return answered }
        let clause = Parser.parse(source: "#if \(question)\n#endif").statements.first?.item.as(IfConfigDeclSyntax.self)
        func isTrue(unknown: Bool) -> Bool {
            clause?.activeClause(in: HostBuildConfiguration(known, unknown: unknown)).clause != nil
        }
        let (most, least) = (isTrue(unknown: true), isTrue(unknown: false))
        let state: ConditionState = most == least ? (most ? .set : .unset) : .undecided
        questions[question] = state
        return state
    }
}

private extension ConditionState {

    var negated: Self {
        switch self {
        case .set: .unset
        case .unset: .set
        case .undecided: .undecided
        }
    }

    func and(_ other: Self) -> Self {
        if self == .unset || other == .unset { return .unset }
        return self == .set ? other : self
    }

    func or(_ other: Self) -> Self { negated.and(other.negated).negated }
}
