/// The mutation surface shared by the value-semantics, defensive-copy and stable-identity discoverers.
extension MutationMethod {

    /// The instance methods of `typeName` that `isMutation` accepts, sorted for deterministic output.
    /// `isMutating` is read off the declaration for a struct; a class's methods never carry it.
    static func surface(
        of typeName: String,
        functions: [FunctionSummary],
        where isMutation: (FunctionSummary) -> Bool
    ) -> [Self] {
        functions
            .filter { $0.containingTypeName == typeName && !$0.isStatic && isMutation($0) }
            .map { summary in
                Self(
                    name: summary.name,
                    isMutating: summary.isMutating,
                    parameterCount: summary.parameters.count,
                    arguments: defaultArguments(of: summary)
                )
            }
            .sorted(by: MutationMethodOrdering.byNameThenParameterCount)
    }

    /// `summary`'s defaults as a call's arguments, or `nil` when one can't be written, the call isn't a
    /// whole statement (something to `try` or `await`, an actor to hop to, a generic parameter to fix),
    /// or no label says which method is meant: a closure property and an inherited method both take
    /// `target.drop(1)`.
    private static func defaultArguments(of summary: FunctionSummary) -> String? {
        let arguments = summary.parameters.compactMap(\.defaultArgument)
        guard arguments.count == summary.parameters.count,
              summary.parameters.contains(where: { $0.label != nil }),
              !summary.isThrows, !summary.isAsync,
              summary.globalActor == nil, summary.genericParameters.isEmpty else { return nil }
        return arguments.joined(separator: ", ")
    }
}
