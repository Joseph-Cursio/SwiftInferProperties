/// Which declaration each seed names.
///
/// A seed says `(file, line, symbol)` and the scan knows declarations. Joining on the file and the bare
/// name alone made two overloads in one file the same function: the first took the law and the other
/// was dropped without a word (#755).
///
/// **Each file is judged alone.** A seed is for the file its path ends in, so one written for a
/// like-named file elsewhere, or for a target this run does not scan, says nothing about this file.
/// (A manifest written from a child folder can spell a path that ends two scanned files. It names both.)
///
/// **The line decides.** The linter reports a declaration's first line, attributes included, and the
/// scan's `location` is the `func` keyword, so a seed lands anywhere from one to the other. The
/// idempotency rule is the exception: it reports the offending *call*, so its seeds land anywhere in
/// the declaration. They are told by `effect`, which only that rule writes: on a private function the
/// linter exports them as `restricted-function` and keeps the call's line.
///
/// **A line that fits nothing has two readings, and the seed cannot say which.** The source moved after
/// the manifest was written, or the linter named something this scan never records: a function nested in
/// another, an inactive `#if` branch, an unavailable declaration. So a name only decides when *no* seed
/// of that name landed in the file, and then for as many functions as there were seeded lines. Once one
/// has landed, a leftover seed moves nowhere. Either way the namesakes left without one are `unnamed`,
/// for the caller to report.
public struct SeededDeclarations {

    private var seedsByLocation: [SourceLocation: [SeedManifest.Seed]] = [:]
    private var guessed: Set<SourceLocation> = []

    /// Same-named declarations of one scanned file.
    private struct Namesakes: Hashable {
        let key: String
        let file: String
    }

    /// Declarations sharing a name and a file with a seed that landed on nothing, and named by none.
    public private(set) var unnamed: [FunctionSummary] = []

    /// - Parameter rank: how well a declaration fits when only its name can decide: lower first, `nil`
    ///   for one that could not take the law at all. A seed's own line is never overruled by it.
    public init(
        seeds: [SeedManifest.Seed],
        among summaries: [FunctionSummary],
        rank: (FunctionSummary) -> Int? = { _ in 0 }
    ) {
        let seedsByName = Dictionary(grouping: seeds) { SymbolJoinKey.make(file: $0.file, symbol: $0.symbol) }
        var namesakes: [Namesakes: [SourceLocation: FunctionSummary]] = [:]
        for summary in summaries {
            let key = SymbolJoinKey.make(for: summary)
            guard seedsByName[key] != nil else { continue }
            namesakes[Namesakes(key: key, file: summary.location.file), default: [:]][summary.location] = summary
        }
        for (group, declarations) in namesakes {
            let seedsHere = (seedsByName[group.key] ?? []).filter { Self.samePath($0.file, group.file) }
            assign(seedsHere, to: declarations.values.sorted { $0.location < $1.location }, rank: rank)
        }
        unnamed.sort { $0.location < $1.location }
    }

    /// The seeds naming `summary`, in manifest order. Two rules can seed one function.
    public func seeds(for summary: FunctionSummary) -> [SeedManifest.Seed] {
        seedsByLocation[summary.location] ?? []
    }

    /// Whether a seed names `summary`.
    public func names(_ summary: FunctionSummary) -> Bool {
        seedsByLocation[summary.location] != nil
    }

    /// Whether a seed names `summary`, or names one of its namesakes with nothing to say which.
    public func mayName(_ summary: FunctionSummary) -> Bool {
        names(summary) || guessed.contains(summary.location)
    }

    private mutating func assign(
        _ seeds: [SeedManifest.Seed],
        to declarations: [FunctionSummary],
        rank: (FunctionSummary) -> Int?
    ) {
        var byHeaderLine: [Int: [FunctionSummary]] = [:]
        for declaration in declarations {
            let first = declaration.declaredLines.lowerBound
            for line in first...max(first, declaration.location.line) {
                byHeaderLine[line, default: []].append(declaration)
            }
        }

        var unplaced: [SeedManifest.Seed] = []
        for seed in seeds {
            let holders = Self.pointsAtACall(seed)
                ? declarations.filter { $0.declaredLines.contains(seed.line) }
                : byHeaderLine[seed.line] ?? []
            if holders.isEmpty { unplaced.append(seed) }
            for holder in holders { seedsByLocation[holder.location, default: []].append(seed) }
        }
        guard !unplaced.isEmpty else { return }
        if declarations.contains(where: names) {
            unnamed += declarations.filter { !names($0) && rank($0) == 0 }
        } else {
            place(unplaced, byNameAmong: declarations, rank: rank)
        }
    }

    /// One declaration per seeded line, best rank first. Seeds pointing at calls count once between
    /// them: several can come from one function.
    private mutating func place(
        _ seeds: [SeedManifest.Seed],
        byNameAmong declarations: [FunctionSummary],
        rank: (FunctionSummary) -> Int?
    ) {
        guessed.formUnion(declarations.map(\.location))
        let byLine = Dictionary(grouping: seeds.filter { !Self.pointsAtACall($0) }, by: \.line)
        let claims = byLine.isEmpty ? [seeds] : byLine.sorted { $0.key < $1.key }.map(\.value)
        // `declarations` is in source order, and stays so within a rank.
        let best = Dictionary(grouping: declarations.filter { rank($0) != nil }) { rank($0) ?? 0 }
            .sorted { $0.key < $1.key }.flatMap(\.value)
        let chosen = best.prefix(claims.count).sorted { $0.location < $1.location }
        for (claim, declaration) in zip(claims, chosen) { seedsByLocation[declaration.location] = claim }
        unnamed += best.dropFirst(claims.count).filter { rank($0) == 0 }
    }

    /// Whether the seed's line is a call inside the function rather than the function's own.
    private static func pointsAtACall(_ seed: SeedManifest.Seed) -> Bool {
        seed.kind == .idempotency || seed.effect != nil
    }

    /// Whether two spellings can be one file: the linter writes a path relative to its own root and the
    /// scan an absolute one, so one ends in the other.
    private static func samePath(_ one: String, _ other: String) -> Bool {
        one == other || one.hasSuffix("/" + other) || other.hasSuffix("/" + one)
    }
}
