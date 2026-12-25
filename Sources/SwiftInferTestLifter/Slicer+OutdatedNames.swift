import SwiftSyntax

extension Slicer {

    /// What may no longer be true by the time the assertion runs.
    struct Outdated {
        /// Bound names that may not hold what their initializers say.
        var names: Set<String> = []
        /// Statements that read a name which may have changed since, such as `#expect(a < b)`.
        var statements: Set<SyntaxIdentifier> = []
    }

    /// The bindings and statements that may be out of date when the assertion at `anchorIndex` runs.
    ///
    /// A binding goes out of date when a later statement changes its name, or a name that its
    /// initializer reads. The second is for the input and the values in between:
    ///
    /// ```swift
    /// let back = unpack(pack(value))
    /// value.reset()
    /// #expect(back == value)          // `value` isn't what was packed
    /// ```
    ///
    /// Where the change comes first, the binding is made from the changed value, and so is read:
    /// building an input up with `var value = Doc(); value.stamp = 3` is fine. A change after the
    /// assertion doesn't matter.
    ///
    /// - Parameters:
    ///   - declared: The names that the test declares.
    ///   - references: The types whose methods can change what a `let` holds.
    ///   - steps: Names that the assertion depends on.
    static func outdated(
        before anchorIndex: Int,
        in items: [CodeBlockItemSyntax],
        declared: ScopeNames,
        references: ReferenceTypes,
        steps: Set<String>
    ) -> Outdated {
        func places(_ names: Set<String>) -> PlaceNames { PlaceNames(names, locals: declared.all) }
        var changedSince = places([])
        var outdated = Outdated()
        for item in items[..<anchorIndex].reversed() {
            let binding = boundName(of: item)
            if let binding {
                let reads = binding.initializer.map(PlaceNames.read(by:)) ?? []
                if places(reads.union([binding.name])).overlaps(changedSince) {
                    outdated.names.insert(binding.name)
                }
            } else if let compared = comparison(in: item),
                      places(PlaceNames.read(by: compared)).overlaps(changedSince) {
                outdated.statements.insert(item.id)
            }
            changedSince.formUnion(places(ChangedNames.changed(
                by: item,
                declared: declared,
                references: references,
                isStep: binding.map { steps.contains($0.name) } ?? false
            )))
        }
        return outdated
    }

    /// What an expression statement compares: all of it, but only the condition of an `#expect`, since
    /// the names in its comment are no part of the law.
    private static func comparison(in item: CodeBlockItemSyntax) -> ExprSyntax? {
        guard case .expr(let expression) = item.item else { return nil }
        guard let macro = expression.as(MacroExpansionExprSyntax.self) else { return expression }
        return macro.arguments.first?.expression
    }
}
