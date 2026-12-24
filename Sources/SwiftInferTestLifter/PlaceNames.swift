import SwiftSyntax

private final class PlaceReader: SyntaxVisitor {
    private(set) var names: Set<String> = []

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        guard let property = node.propertyOfSelf else { return .visitChildren }
        names.insert(property)
        return .skipChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        if !node.isNameOnlyPosition { names.insert(node.baseName.text) }
        return .visitChildren
    }
}

/// The places that code reads or changes, by the name each starts from: `back` for `back.items[0]`.
///
/// A property reached through `self` has its `self`: `self.codec` for `self.codec.rules`. That keeps
/// it apart from a local of the same name, and from the other properties.
struct PlaceNames {
    private(set) var names: Set<String>

    /// - Parameter locals: Names that the test itself declares. Any other bare name may be a property,
    ///   so `codec` and `self.codec` are one place unless the test has a `codec` of its own.
    init(_ written: Set<String>, locals: Set<String>) {
        names = written
        for name in written {
            guard let dot = name.firstIndex(of: ".") else { continue }
            let property = String(name[name.index(after: dot)...])
            if !locals.contains(property) { names.insert(property) }
        }
    }

    /// Whether a change to `changed` can change what is read here. `self` on its own is all of its
    /// properties.
    func overlaps(_ changed: Self) -> Bool {
        !names.isDisjoint(with: changed.names)
            || (names.contains("self") && changed.names.contains { $0.hasPrefix("self.") })
            || (changed.names.contains("self") && names.contains { $0.hasPrefix("self.") })
    }

    mutating func formUnion(_ other: Self) {
        names.formUnion(other.names)
    }

    /// The places that `expression` reads.
    static func read(by expression: ExprSyntax) -> Set<String> {
        let reader = PlaceReader(viewMode: .sourceAccurate)
        reader.walk(expression)
        return reader.names
    }
}

extension MemberAccessExprSyntax {
    /// `self.codec` or `Self.codec`, if that is what this is.
    var propertyOfSelf: String? {
        guard let base = base?.as(DeclReferenceExprSyntax.self)?.baseName.text,
              base == "self" || base == "Self" else { return nil }
        return "\(base).\(declName.baseName.text)"
    }
}
