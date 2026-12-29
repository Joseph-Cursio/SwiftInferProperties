import SwiftSyntax

/// Reducers that declare more than a State and an Action, where the rest have defaults:
/// `func reduce(_ state: State, _ action: Action, log: Bool = false) -> State` is called as
/// `reduce(state, action, log: false)`.
extension ReducerDiscoverer {

    /// The two parameters every reducer has, and the others, which all have a default a call can pass.
    struct CallParameters {
        let first: FunctionParameterSyntax
        let second: FunctionParameterSyntax
        let rest: [FunctionParameterSyntax]
    }

    /// `node`'s parameters as a call, or `nil` when it needs a third value. Two declared parameters are
    /// always the two, defaults or not. Any after them must be labelled and have a literal default, so
    /// that the call can pass them, and nothing may hide the function.
    static func callParameters(of node: FunctionDeclSyntax) -> CallParameters? {
        let declared = Array(node.signature.parameterClause.parameters)
        guard declared.count >= 2, declared.prefix(2).allSatisfy({ $0.ellipsis == nil }) else { return nil }
        let rest = Array(declared.dropFirst(2))
        guard rest.isEmpty || (node.isPlainlyDeclared && declared.prefix(2).allSatisfy { $0.defaultValue == nil }),
              rest.allSatisfy({ $0.firstName.text != "_" && DefaultArgument.canWrite($0) }) else { return nil }
        return CallParameters(first: declared[0], second: declared[1], rest: rest)
    }

    /// `candidates` without the defaulted ones that aren't the only declaration of their name: see
    /// `DeclaredNames`. The others stay, and `mayBePassedOver` only if a call could reach another of the name.
    /// `readFiles` reads the sources again for that, and only if a candidate needs it. `variables` are the names of all
    /// their global and static variables that a call could run.
    static func droppingAmbiguous(
        _ candidates: [ReducerCandidate],
        variables: Set<String>,
        readFiles: () throws -> [(source: String, path: String)]
    ) rethrows -> [ReducerCandidate] {
        func isShadowed(_ candidate: ReducerCandidate) -> Bool {
            variables.contains(DeclaredNames.withoutBackticks(candidate.functionName))
        }
        guard candidates.contains(where: {
            $0.mayBePassedOver || !$0.defaultedArguments.isEmpty || isShadowed($0)
        }) else { return candidates }
        let declarations = DeclaredNames(compiledIn: try readFiles())
        return candidates.compactMap { candidate in
            let (name, type) = (candidate.functionName, candidate.enclosingTypeName)
            guard candidate.defaultedArguments.isEmpty || declarations.isUnique(name, of: type) else { return nil }
            let isLabelled = !candidate.leadingLabels.isEmpty
            var kept = candidate
            kept.mayBePassedOver = (candidate.mayBePassedOver && declarations.hasRival(name, of: type))
                || (isShadowed(candidate) && declarations.hasRivalVariable(name, of: type, isLabelled: isLabelled))
            return kept
        }
    }

    /// `candidates` without the defaulted ones that aren't named like a reducer, or that share their type
    /// and function name with another candidate. The two would share their identities, so one's evidence
    /// would be shown for the other, and `--reducer` couldn't tell them apart. A reducer that takes just
    /// the State and Action is never dropped.
    public static func admittingDefaulted(_ candidates: [ReducerCandidate]) -> [ReducerCandidate] {
        // An extension spells `Outer.App` where the declaration inside `Outer` spells `App`.
        func name(_ candidate: ReducerCandidate) -> String {
            let type = DeclaredNames.lastComponent(of: candidate.enclosingTypeName ?? "")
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

extension FunctionDeclSyntax {

    /// What a call to this function writes before each of the two values. Nothing for an operator, whatever
    /// its declaration has.
    func callLabels(of parameters: ReducerDiscoverer.CallParameters) -> [String] {
        guard case .identifier = name.tokenKind else { return ["_", "_"] }
        return [parameters.first.firstName.text, parameters.second.firstName.text]
    }
}
