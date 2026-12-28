import Foundation

/// The functions `GeneratorResolver.supportingDeclarations` holds, picked by what calls them.
///
/// The resolver writes one `func __gen<Type>(_ budget: Int)` for each type that contains
/// itself. When types contain each other (`Person` has teams, `Team` has members), each of them
/// may have a function that calls the others'. Code that calls one needs them all.
enum RecursiveHelpers {

    /// The declarations that `code` calls, directly or through another one, in their given order.
    ///
    /// The others are left out. The resolver also makes functions for carriers that end up
    /// blocked, and those can name a type the generated file cannot see.
    static func needed(by code: [String], from declarations: [String]) -> [String] {
        var needed: Set<Int> = []
        var unread = code
        while let text = unread.popLast(), needed.count < declarations.count {
            for (position, declaration) in declarations.enumerated() where !needed.contains(position) {
                guard let name = name(in: declaration), text.contains("\(name)(") else { continue }
                needed.insert(position)
                unread.append(declaration)
            }
        }
        return declarations.indices.filter(needed.contains).map { declarations[$0] }
    }

    /// The functions `code` needs, as text for the file scope of the file that holds `code`; `""`
    /// when it needs none.
    static func fileScope(for code: [String], from declarations: [String]) -> String {
        fileScope(needed(by: code, from: declarations))
    }

    /// `declarations` as text for the file scope of a file that a test target compiles.
    ///
    /// `private`, because two generated files can share a target. All of them must be: one that isn't
    /// makes the others an "invalid redeclaration". `nonisolated`, because a generator runs on no
    /// actor, and in a target whose default isolation is the main actor a plain function would be on it.
    static func fileScope(_ declarations: [String]) -> String {
        declarations
            .map { $0.replacingOccurrences(of: "func __", with: "nonisolated private func __") }
            .joined(separator: "\n\n")
    }

    /// The types that `declarations` make values of.
    ///
    /// Each must be `Sendable`, because a function ends in `Gen<[Node]>.always([])` and `always` asks
    /// for that. It holds for a type that no stub names, reached only through another one.
    static func drawnTypes(_ declarations: [String]) -> Set<String> {
        Set(declarations.compactMap { declaration in
            declaration.firstMatch(of: /-> Generator<(.+), AnySequence<Any>> \{/).map { String($0.1) }
        })
    }

    /// The name of the function that `declaration` declares: what stands between `func ` and `(`.
    ///
    /// Read off the declaration rather than rebuilt from a type's name, because the kit's
    /// `RecursiveGeneratorEmitter.helperName(for:)` owns the spelling. `nil` when there is no
    /// such function, and then nothing counts as a call to it.
    static func name(in declaration: String) -> String? {
        guard let start = declaration.range(of: "func __")?.lowerBound else { return nil }
        let name = declaration[start...].dropFirst("func ".count).prefix { $0 != "(" }
        return String(name)
    }
}
