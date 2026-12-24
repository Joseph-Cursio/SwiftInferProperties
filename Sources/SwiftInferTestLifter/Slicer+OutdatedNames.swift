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
    ///   - variables: Names that the test declares with `var`.
    ///   - steps: Names that the assertion depends on.
    static func outdated(
        before anchorIndex: Int,
        in items: [CodeBlockItemSyntax],
        variables: Set<String>,
        steps: Set<String>
    ) -> Outdated {
        var changedSince: Set<String> = []
        var outdated = Outdated()
        for item in items[..<anchorIndex].reversed() {
            let binding = boundName(of: item)
            if let binding {
                let reads = binding.initializer.map { identifierNames(in: [$0]) } ?? []
                if !changedSince.isDisjoint(with: reads.union([binding.name])) {
                    outdated.names.insert(binding.name)
                }
            } else if case .expr(let expression) = item.item,
                      !changedSince.isDisjoint(with: identifierNames(in: [expression])) {
                outdated.statements.insert(item.id)
            }
            changedSince.formUnion(ChangedNames.changed(
                by: item,
                variables: variables,
                isStep: binding.map { steps.contains($0.name) } ?? false
            ))
        }
        return outdated
    }

    /// The names that `body` declares with `var`, wherever and however: `var x`, `var (x, y)`,
    /// `guard var x`, `for var x`, `case .some(var x)`. A stored property is declared outside a
    /// test's body, so it isn't one of them.
    static func declaredVariables(in body: CodeBlockSyntax) -> Set<String> {
        let collector = VariableCollector(viewMode: .sourceAccurate)
        collector.walk(body)
        return collector.names
    }
}
