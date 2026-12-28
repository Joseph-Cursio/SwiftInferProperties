import Foundation

/// Recognizes identity-stability candidates from a scanned corpus (pbt-book
/// Ch. 9 §9.3.3) — a textual corpus fold over `TypeDecl`s + `FunctionSummary`s.
///
/// A candidate is a **`class`** that (1) conforms to `Hashable` (folded across
/// its decls' inheritance clauses) and (2) has a mutation surface (non-`static`
/// `Void` instance methods — classes don't mark mutators `mutating`). The signal
/// is intentionally broad; the verifier confirms whether a mutation actually
/// disturbs the hash / equality. An all-immutable `Hashable` class (no mutation
/// surface) can't drift and is not surfaced.
public enum StableIdentityDiscoverer {

    /// `Hashable` classes with a mutation surface: the candidates whose identity could drift.
    public static func discover(
        typeDecls: [TypeDecl],
        functions: [FunctionSummary]
    ) -> [StableIdentityCandidate] {
        discover(typeDecls: typeDecls, functions: functions, names: DeclaredNames())
    }

    /// `names` are the scanned sources' `DeclaredNames`, read only for a method that has defaults. Without
    /// them, no method is called with its defaults.
    static func discover(
        typeDecls: [TypeDecl],
        functions: [FunctionSummary],
        names: @autoclosure () -> DeclaredNames
    ) -> [StableIdentityCandidate] {
        lazy var declarations = names()
        let hashableClasses = foldHashableClasses(typeDecls)
        var candidates: [StableIdentityCandidate] = []
        var seen: Set<String> = []
        for decl in typeDecls where decl.kind == .class {
            guard !seen.contains(decl.name), hashableClasses.contains(decl.name) else { continue }
            seen.insert(decl.name)

            let surface = mutationSurface(of: decl.name, functions: functions, names: declarations)
            guard !surface.isEmpty else { continue }   // immutable identity → can't drift

            candidates.append(StableIdentityCandidate(
                typeName: decl.name,
                location: decl.location,
                mutationSurface: surface
            ))
        }
        return candidates.sorted(by: SourceLocatedCandidateOrdering.byLocationThenTypeName)
    }

    /// Convenience: scan a source directory and discover candidates.
    public static func discover(directory: URL) throws -> [StableIdentityCandidate] {
        let corpus = try FunctionScanner.scanCorpus(directory: directory)
        return discover(
            typeDecls: corpus.typeDecls, functions: corpus.summaries, names: DeclaredNames(directory: directory)
        )
    }

    /// The same, under a purity the caller already built for this directory's project — so a
    /// caller running several discoverers over one directory parses its universe once. A value
    /// built for another project is rejected (`FunctionScanner.ScanError.foreignPurity`).
    public static func discover(directory: URL, purity: PackagePurity) throws -> [StableIdentityCandidate] {
        let corpus = try FunctionScanner.scanCorpus(directory: directory, purity: purity)
        return discover(
            typeDecls: corpus.typeDecls, functions: corpus.summaries, names: DeclaredNames(directory: directory)
        )
    }

    // MARK: - Signals

    /// Class names that list `Hashable` in some decl's inheritance clause
    /// (primary or extension).
    static func foldHashableClasses(_ typeDecls: [TypeDecl]) -> Set<String> {
        var classes: Set<String> = []
        var names: Set<String> = []
        for decl in typeDecls where decl.kind == .class {
            names.insert(decl.name)
        }
        for decl in typeDecls where names.contains(decl.name) {
            if decl.inheritedTypes.contains("Hashable") {
                classes.insert(decl.name)
            }
        }
        return classes
    }

    /// Non-`static`, `Void`-returning instance methods — the mutation surface
    /// (a class's mutators aren't marked `mutating`, so a `Void` return is the
    /// signal). Sorted by name.
    static func mutationSurface(
        of typeName: String,
        functions: [FunctionSummary],
        names: @autoclosure () -> DeclaredNames = DeclaredNames()
    ) -> [MutationMethod] {
        MutationMethod.surface(of: typeName, functions: functions, names: names()) {
            returnsVoid($0.returnTypeText)
        }
    }

    private static func returnsVoid(_ returnTypeText: String?) -> Bool {
        guard let text = returnTypeText else { return true }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed == "Void" || trimmed == "()"
    }
}
