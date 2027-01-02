/// The type that declares a function, or the fact that none does.
///
/// Persisted as `SemanticIndexEntry.secondaryOwner` (#875). A type of its own rather than a
/// `String?`, because the column has three states: a type, a free function, and `nil` for *not
/// recorded*. Read as one, the last two would call a free function where the suggestion names a
/// method of a type this index never learned.
public struct FunctionOwner: Codable, Sendable, Equatable {

    /// The full path of the type, as a call has to spell it. `nil` for a free function.
    public let qualifiedTypeName: String?

    /// Where the function is, in the form of `SemanticIndexEntry.location`. It says which module to
    /// import: two targets can each have a type of this name.
    public let location: String?

    public init(qualifiedTypeName: String?, location: String? = nil) {
        self.qualifiedTypeName = qualifiedTypeName
        self.location = location
    }

    /// The owner of the second function that `suggestion`'s evidence names.
    ///
    /// A law lifted from a test names no type for either function. Both then fall back to the
    /// suggestion's carrier, as the first always did.
    public static func ofSecondFunction(in suggestion: Suggestion) -> Self? {
        guard suggestion.evidence.count >= 2 else { return nil }
        let halves = suggestion.evidence.map(\.qualifiedTypeName)
        return Self(
            qualifiedTypeName: halves[1] ?? (halves[0] == nil ? suggestion.carrier : nil),
            location: "\(suggestion.evidence[1].location)"
        )
    }
}
