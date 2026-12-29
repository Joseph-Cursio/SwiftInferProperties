import SwiftSyntax

extension ExtensionDeclSyntax {

    /// `["Shop", ".Till"]` for `extension Shop.Till`, so that a type declared inside has its whole path. The
    /// dot marks a name that is only part of what the extension wrote.
    var extendedTypePath: [String] {
        let names = extendedType.trimmedDescription.split { $0 == "." }
            .map { $0.prefix { $0 != "<" }.filter { $0 != "`" } }
        return names.prefix(1) + names.dropFirst().map { ".\($0)" }
    }
}

extension [String] {

    /// Whether the innermost of these types are `path`: `["Shop", "Till", "Action"]` ends in `Till.Action`.
    /// The `Action` of `extension Shop.Till` doesn't, as it has to be another `Till` that is named so.
    func ends(in path: [String]) -> Bool {
        let innermost = suffix(path.count)
        guard innermost.count == path.count, innermost.first == path.first else { return false }
        return zip(innermost, path).dropFirst().allSatisfy { $0 == $1 || $0 == ".\($1)" }
    }
}
