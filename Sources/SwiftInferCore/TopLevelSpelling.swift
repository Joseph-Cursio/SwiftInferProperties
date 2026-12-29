/// A reducer's types spelled as another file must spell them: `Shop.App` for an `App` declared inside
/// `Shop`. There, `App` alone can be another type or the module, whose `reduce` would then run instead.
///
/// For generated code only. Reports, pins and evidence keep the candidate's own, shorter names.
public struct TopLevelSpelling: Sendable, Equatable, Codable {

    /// The type around the reducer, `nil` for a free function.
    public var type: String?
    public var state: String
    public var action: String

    /// The first name in `type` when that is a type: the scanned sources declare one, or extend it. `nil`
    /// for `extension App.Router` in a module `App` with no such type: there `App` is the module.
    public var declaredRoot: String?

    public init(type: String?, state: String, action: String, declaredRoot: String? = nil) {
        self.type = type
        self.state = state
        self.action = action
        self.declaredRoot = declaredRoot
    }
}

public extension ReducerCandidate {

    /// The names generated code writes: `topLevelSpelling`, or the candidate's own when it has none.
    var spelled: TopLevelSpelling {
        topLevelSpelling ?? TopLevelSpelling(type: enclosingTypeName, state: stateTypeName, action: actionTypeName)
    }
}

extension DeclaredTypeIndex {

    /// `candidate`'s types, resolved from inside `scope` the way Swift looks a name up.
    func spelling(of candidate: ReducerCandidate, scope: [String]) -> TopLevelSpelling {
        let root = scope.first?.prefix { $0 != "." && $0 != "<" }.description
        // `extension App` extends a type, whoever declares it: a module can't be extended.
        let isType = root != nil && scope.first?.contains(".") == false
        return TopLevelSpelling(
            type: scope.isEmpty ? nil : scope.joined(separator: "."),
            state: spelledFromTopLevel(candidate.stateTypeName, scope: scope),
            action: spelledFromTopLevel(candidate.actionTypeName, scope: scope),
            declaredRoot: root.flatMap { isType || isDeclared($0, in: []) ? $0 : nil }
        )
    }

    /// `[Shop.Item]` for the `[Item]` written inside `Shop`: every name that starts a path gets the types
    /// around its innermost declaration. A name the sources don't declare stays as it is.
    func spelledFromTopLevel(_ spelled: String, scope: [String]) -> String {
        var result = ""
        var name = ""
        func finishName() {
            let depth = name.isEmpty || result.last == "." ? nil : stride(from: scope.count, to: 0, by: -1)
                .first { isDeclared(name, in: Array(scope.prefix($0))) }
            result += (depth.map { scope.prefix($0) } ?? []).map { "\($0)." }.joined() + name
            name = ""
        }
        for character in spelled {
            if character.isLetter || character.isNumber || character == "_" || character == "`" {
                name.append(character)
            } else {
                finishName()
                result.append(character)
            }
        }
        finishName()
        return result
    }
}
