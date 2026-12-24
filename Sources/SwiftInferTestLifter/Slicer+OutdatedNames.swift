import SwiftSyntax

extension Slicer {

    /// The bound names that may not hold what their initializers say by the time the assertion at
    /// `anchorIndex` runs.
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
    /// - Parameter steps: Names that the assertion depends on.
    static func outdatedNames(
        before anchorIndex: Int,
        in items: [CodeBlockItemSyntax],
        steps: Set<String>
    ) -> Set<String> {
        let earlier = items[..<anchorIndex]
        let variables = earlier.reduce(into: Set<String>()) { $0.formUnion($1.declaredVariables) }
        var changedSince: Set<String> = []
        var outdated: Set<String> = []
        for item in earlier.reversed() {
            let binding = boundName(of: item)
            if let binding {
                let reads = binding.initializer.map { identifierNames(in: [$0]) } ?? []
                if !changedSince.isDisjoint(with: reads.union([binding.name])) {
                    outdated.insert(binding.name)
                }
            }
            changedSince.formUnion(ChangedNames.changed(
                by: item,
                variables: variables,
                isStep: binding.map { steps.contains($0.name) } ?? false
            ))
        }
        return outdated
    }
}

private extension CodeBlockItemSyntax {
    /// The names that a `var` declares here.
    var declaredVariables: [String] {
        guard let declaration = item.as(VariableDeclSyntax.self),
              declaration.bindingSpecifier.tokenKind == .keyword(.var) else { return [] }
        return declaration.bindings.compactMap { binding in
            binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
        }
    }
}
