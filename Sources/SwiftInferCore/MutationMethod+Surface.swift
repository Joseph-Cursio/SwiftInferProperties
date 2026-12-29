/// The mutation surface shared by the value-semantics, defensive-copy and stable-identity discoverers.
extension MutationMethod {

    /// The instance methods of `typeName` that `isMutation` accepts, sorted for deterministic output.
    /// `isMutating` is read off the declaration for a struct; a class's methods never carry it.
    /// A method that isn't the only one of its name isn't called with its defaults: see `DeclaredNames`.
    static func surface(
        of typeName: String,
        functions: [FunctionSummary],
        names: @autoclosure () -> DeclaredNames,
        where isMutation: (FunctionSummary) -> Bool
    ) -> [Self] {
        lazy var declarations = names()
        return functions
            .filter { $0.containingTypeName == typeName && !$0.isStatic && isMutation($0) }
            .map { summary in
                let defaults = defaultArguments(of: summary)
                let isCallable = defaults != nil
                    && declarations.isUnique(summary.name, of: typeName)
                return Self(
                    name: summary.name,
                    isMutating: summary.isMutating,
                    parameterCount: summary.parameters.count,
                    arguments: isCallable ? defaults : nil
                )
            }
            .sorted(by: MutationMethodOrdering.byNameThenParameterCount)
    }

    /// `summary`'s defaults, or `nil` when one can't be written, the call isn't a whole statement
    /// (something to `try` or `await`, an actor to hop to, a generic parameter to fix), or no parameter
    /// has a label.
    private static func defaultArguments(of summary: FunctionSummary) -> [DefaultArgument]? {
        let arguments = summary.parameters.compactMap(\.defaultArgument)
        guard arguments.count == summary.parameters.count,
              summary.parameters.contains(where: { $0.label != nil }),
              !summary.isThrows, !summary.isAsync,
              summary.globalActor == nil, summary.genericParameters.isEmpty else { return nil }
        return arguments
    }
}
