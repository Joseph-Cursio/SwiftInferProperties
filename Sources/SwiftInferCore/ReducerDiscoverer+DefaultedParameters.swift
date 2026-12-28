import SwiftSyntax

/// Reducers that declare more than a State and an Action, where the rest have defaults:
/// `func reduce(_ state: State, _ action: Action, log: Bool = false) -> State` is called as
/// `reduce(state, action, log: false)`.
extension ReducerDiscoverer {

    /// The two parameters every reducer has, and the arguments for the others.
    struct CallParameters {
        let first: FunctionParameterSyntax
        let second: FunctionParameterSyntax
        let defaults: [String]
    }

    /// `node`'s parameters as a call, or `nil` when it needs a third value. Two declared parameters are
    /// always the two, defaults or not. Any after them must be labelled and have a literal default, so
    /// that the call can name them and runs this function rather than an overload without them.
    static func callParameters(of node: FunctionDeclSyntax) -> CallParameters? {
        let declared = Array(node.signature.parameterClause.parameters)
        guard declared.count >= 2 else { return nil }
        let rest = declared.dropFirst(2)
        let defaults = rest.filter { $0.firstName.text != "_" }.compactMap(DefaultArgument.text)
        guard defaults.count == rest.count,
              rest.isEmpty || declared.prefix(2).allSatisfy({ $0.defaultValue == nil }) else { return nil }
        return CallParameters(first: declared[0], second: declared[1], defaults: defaults)
    }

    /// `candidates` without the defaulted ones that aren't named like a reducer, or that share their type
    /// and function name with another candidate. The two would share their identities, so one's evidence
    /// would be shown for the other, and `--reducer` couldn't tell them apart. A reducer that takes just
    /// the State and Action is never dropped.
    public static func admittingDefaulted(_ candidates: [ReducerCandidate]) -> [ReducerCandidate] {
        // An extension spells `Outer.App` where the declaration inside `Outer` spells `App`.
        func name(_ candidate: ReducerCandidate) -> String {
            let type = candidate.enclosingTypeName?.split(separator: ".").last.map(String.init) ?? ""
            return "\(type).\(candidate.functionName)"
        }
        let counts = Dictionary(grouping: candidates, by: name).mapValues(\.count)
        return candidates.filter { candidate in
            candidate.defaultedArguments.isEmpty || (isNamedLikeAReducer(candidate) && counts[name(candidate)] == 1)
        }
    }

    /// Two values in and the first type out is the shape of `sign(url, expires, headers: = [:]) -> URL`
    /// too. All 17 functions the shape alone admitted in a survey of 120 local source folders were such
    /// helpers, so the function or its Action has to be named like a reducer's.
    private static func isNamedLikeAReducer(_ candidate: ReducerCandidate) -> Bool {
        let action = candidate.actionTypeName.prefix { $0 != "<" && $0 != "?" }
        return candidate.functionName.lowercased().contains("reduc")
            || ["Action", "Event", "Message", "Msg", "Intent", "Mutation"].contains { action.hasSuffix($0) }
    }
}
