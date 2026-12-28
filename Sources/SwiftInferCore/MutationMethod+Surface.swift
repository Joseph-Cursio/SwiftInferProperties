/// The mutation surface shared by the value-semantics, defensive-copy and stable-identity discoverers.
extension MutationMethod {

    /// The instance methods of `typeName` that `isMutation` accepts, sorted for deterministic output.
    /// `isMutating` is read off the declaration for a struct; a class's methods never carry it.
    /// `properties` are the type's stored ones: with `callAsFunction(by:)`, one named `bump` takes the call
    /// `target.bump(by: 1)` from the method, so the verifier doesn't make it.
    static func surface(
        of typeName: String,
        functions: [FunctionSummary],
        properties: [String],
        where isMutation: (FunctionSummary) -> Bool
    ) -> [Self] {
        let members = functions.filter { $0.containingTypeName == typeName && !$0.isStatic }
        let propertyNames = Set(properties + members.filter(\.isComputedProperty).map(\.name))
        return members
            .filter(isMutation)
            .map { summary in
                Self(
                    name: summary.name,
                    isMutating: summary.isMutating,
                    parameterCount: summary.parameters.count,
                    arguments: propertyNames.contains(summary.name) ? nil : defaultArguments(of: summary)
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
