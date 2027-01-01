import Foundation
import SwiftInferCore

/// **Which modules must the verify stub import?**
///
/// The stub `@testable`-imports the module the *function* lives in. That is necessary and not
/// sufficient: a derived generator for a carrier names the carrier's members, its members'
/// members, and so on — and any of those can be declared in another module. `@testable import`
/// does not re-export, so the stub sees a type it cannot name and the build fails.
///
/// Measured 2026-08-03 over all 126 `predicate` entries: **37 failed exactly this way**, 31 of
/// them on `FunctionSummary` alone.
///
/// ## Why a structural closure rather than scanning the generated source
///
/// The obvious cheap answer is to string-match the emitted recipe against every known type name.
/// It would mostly work and it would be wrong in a way that is hard to see: the recipe is source
/// text, so a type named in a comment counts, a type whose name is a substring of another counts
/// twice, and a type reached only at a later derivation tier does not count at all until someone
/// changes an emitter. The dependency is a fact about the *shape*, so it is read off the shape.
///
/// `GeneratorResolver` already walks these same three edges to derive nested carriers
/// recursively; this walks them to find out who must be imported, which is the same graph asked
/// a different question.
///
/// ## Over-collecting is safe, and that is the design
///
/// Type text is not parsed into a type — it is scanned for identifiers, so `[String: Foo]?`
/// yields `String`, `Foo`, and any other word in it. Nothing is lost by being liberal, because
/// **the declaration-site map is the filter**: an identifier that no scanned declaration claims
/// resolves to no file, and therefore to no import. Stdlib names, generic parameters, and
/// keywords all fall out for free rather than needing a denylist that would go stale.
enum VerifyImportSet {

    /// Every type name reachable from `carrier` through stored members, initializer parameters,
    /// and enum associated values — including `carrier` itself.
    ///
    /// Depth-first — `frontier` is an array popped from the end — with a visited set, so a
    /// recursive type (`indirect enum Tree`) or a cycle between two shapes terminates rather than
    /// walking forever. `IndexedTypeShape` carries no depth limit and the corpus contains genuine
    /// cycles, so the visited set is load-bearing. The **order** is not: the result is a set and
    /// every reachable name is collected either way.
    static func referencedTypeNames(
        carrier: String,
        shapes: [String: IndexedTypeShape],
        aliases: [String: String] = [:]
    ) -> Set<String> {
        var seen: Set<String> = []
        var frontier = [bareName(carrier)] + typePaths(in: carrier).filter { $0.contains(".") }.prefix(1)
        var collected: Set<String> = []

        while let next = frontier.popLast() {
            guard seen.insert(next).inserted else { continue }
            collected.insert(next)
            guard let shape = shapes[next] else { continue }
            for text in referencedTypeTexts(of: shape) {
                for name in names(in: text, writtenIn: next, shapes: shapes, aliases: aliases) {
                    collected.insert(name)
                    // Only a name the scan actually has a shape for can lead anywhere further.
                    if shapes[name] != nil { frontier.append(name) }
                }
            }
        }
        return collected
    }

    /// The three edges a generator traverses when it builds a value of this type.
    private static func referencedTypeTexts(of shape: IndexedTypeShape) -> [String] {
        shape.storedMembers.map(\.typeName)
            + shape.initializers.flatMap { $0.parameters.map(\.typeName) }
            + shape.enumCases.flatMap { $0.associatedValues.map(\.typeName) }
    }

    /// Modules to `@testable import`, given where each type is declared.
    ///
    /// `entryModule` is always included when present — it is the module the law's own function
    /// lives in, and it stays first so the common single-module case emits exactly what it did
    /// before this existed. The rest are sorted, because an import list that reorders between
    /// runs would make two otherwise-identical stubs differ and defeat replay.
    ///
    /// A name that the entry's own module declares needs no other, whatever the map says. The map has
    /// one file for a name, and two targets can each have a type of it; importing both made every use
    /// of it ambiguous (#880). `location` is where the law's function is, as a private type of another
    /// file isn't the one that it uses.
    ///
    /// A type whose declaration site resolves to no module is **silently skipped**.
    /// `VerifyTargetInference` declines nested packages, dependency checkouts and non-`Sources/`
    /// layouts. Failing loudly here would turn a build error that names the missing type into an
    /// argument error that does not.
    ///
    /// **The justification for the checkout case was true when written and is now false.** It
    /// read: *"every one of those is a type the stub genuinely cannot reach by importing
    /// something."* That held while nothing put dependency types in the index. `--scan-
    /// dependencies` (`DependencyTypeShapes`) changed the population: `Effect` is a `public`
    /// type in a package this project already depends on, and a stub **could** name it, given a
    /// product edge it does not currently have.
    ///
    /// Measured 2026-08-09, one binary, one flag, in the package proper: shapes 283 → 2,315,
    /// and both remaining generator gaps — `Effect` and `FunctionSummary` — moved out of
    /// `unsupported-carrier` and into `build-failed: cannot find type … in scope`. The
    /// constraint moved from *the kit cannot generate this carrier* to *the stub cannot name
    /// it*, which is this skip.
    ///
    /// Closing it needs two halves and the first alone is not progress: resolve
    /// `.build/checkouts/<Checkout>/Sources/<Module>/…` to `<Module>`, **and** give the stub
    /// package a `.package` + product edge, since `@testable import <Subject>` does not
    /// re-export its dependencies. Scoped in
    /// `docs/plans/dependency-carrier-imports-scope.md`; deliberately not built here, because
    /// emitting an import the manifest cannot satisfy trades one build failure for another.
    /// (falsifier: `VerifierWorkdir.dependencyProductEdge`)
    static func modules(
        forTypes typeNames: Set<String>,
        entryModule: String?,
        sourceFileByTypeName: [String: String],
        packageRoot: URL,
        location: String? = nil
    ) -> [String] {
        let locations = IndexedLocations(packageRoot: packageRoot)
        var resolved: Set<String> = []
        for name in typeNames {
            guard let file = sourceFileByTypeName[name],
                  let module = VerifyTargetInference.module(
                      forLocation: file,
                      packageRoot: packageRoot
                  ),
                  module != entryModule, !resolved.contains(module),
                  entryModule.map({ locations.declares(name, in: $0, seenFrom: location) }) != true
            else { continue }
            resolved.insert(module)
        }
        guard let entryModule else { return resolved.sorted() }
        return [entryModule] + resolved.sorted()
    }

    /// Identifier-shaped runs in a type's source text. `[String: Foo]?` → `String`, `Foo`.
    ///
    /// Leading underscores are admitted because Swift permits them in type names; digits are
    /// admitted after the first character for the same reason.
    static func identifiers(in typeText: String) -> [String] {
        var found: [String] = []
        var current = ""
        for character in typeText {
            if character.isLetter || character == "_" || (!current.isEmpty && character.isNumber) {
                current.append(character)
            } else if !current.isEmpty {
                found.append(current)
                current = ""
            }
        }
        if !current.isEmpty { found.append(current) }
        return found
    }

    /// What the names in `typeText` stand for inside `type`. In `Grid.Cell`, `Kind` is `Grid.Kind` if there is
    /// one, and not the `Kind` of another module. An alias stands for the names in its target.
    private static func names(
        in typeText: String,
        writtenIn type: String?,
        shapes: [String: IndexedTypeShape],
        aliases: [String: String],
        depth: Int = 0
    ) -> [String] {
        typePaths(in: typeText).flatMap { path -> [String] in
            var scope = type
            while true {
                let candidate = scope.map { "\($0).\(path)" } ?? path
                // The outer type as well: an extension in another module can declare the nested one.
                if shapes[candidate] != nil { return [candidate] + identifiers(in: candidate).prefix(1) }
                if depth < 8, let target = aliases[candidate] {
                    let owner = parent(of: candidate)
                    return names(in: target, writtenIn: owner, shapes: shapes, aliases: aliases, depth: depth + 1)
                }
                guard let current = scope else { return identifiers(in: path) }
                scope = parent(of: current)
            }
        }
    }

    private static func parent(of name: String) -> String? {
        name.lastIndex(of: ".").map { String(name[..<$0]) }
    }

    /// The possibly dotted names in a type's source text. `[Outer.Item: Foo]?` → `Outer.Item`, `Foo`.
    private static func typePaths(in typeText: String) -> [String] {
        typeText.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }.map(String.init)
    }

    /// `Box<Int>` → `Box`. A top-level type's shape is keyed by the bare name, so its lookup must be too.
    private static func bareName(_ typeName: String) -> String {
        identifiers(in: typeName).first ?? typeName
    }
}
